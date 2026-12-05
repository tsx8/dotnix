{
  system,
  data ? null,
}:
let
  btrfsOptions = [
    "compress=zstd"
    "noatime"
  ];
  optionalMountOptions = btrfsOptions ++ [
    "nofail"
    "x-systemd.device-timeout=10s"
  ];
  withData = attrs: if data == null then { } else attrs;
  btrfs = disk: role: subvolumes: {
    type = "btrfs";
    extraArgs = [
      "-L"
      "${disk.labelPrefix}-${role}"
    ];
    mountpoint = "/mnt/btrfs/${disk.labelPrefix}";
    mountOptions = optionalMountOptions ++ [ "subvolid=5" ];
    inherit subvolumes;
  };
  volumes = {
    system = btrfs system "system" {
      "@root" = {
        mountpoint = "/";
        mountOptions = btrfsOptions;
      };
      "@home" = {
        mountpoint = "/home";
        mountOptions = btrfsOptions;
      };
      "@nix" = {
        mountpoint = "/nix";
        mountOptions = btrfsOptions;
      };
    };
  }
  // withData {
    data = btrfs data "data" {
      "@data" = {
        mountpoint = "/data";
        mountOptions = optionalMountOptions;
      };
    };
  };
in
if data != null && system.device == data.device then
  throw "System and data roles must refer to different disks."
else if data != null && system.labelPrefix == data.labelPrefix then
  throw "System and data roles must have distinct Btrfs mountpoints."
else
  {
    disk = {
      system = {
        type = "disk";
        inherit (system) device;
        content = {
          type = "gpt";
          partitions = {
            ESP = {
              label = "${system.labelPrefix}-esp";
              size = "2G";
              type = "EF00";
              content = {
                type = "filesystem";
                format = "vfat";
                mountpoint = "/boot";
                mountOptions = [ "umask=0077" ];
              };
            };
            root = {
              label = "${system.labelPrefix}-root";
              size = "100%";
              content = volumes.system;
            };
          };
        };
      };
    }
    // withData {
      data = {
        type = "disk";
        inherit (data) device;
        content = {
          type = "gpt";
          partitions.data = {
            label = "${data.labelPrefix}-data";
            device = "${data.device}-part1";
            size = "100%";
            content = volumes.data;
          };
        };
      };
    };

    volumes = builtins.mapAttrs (_: volume: {
      mount = volume.mountpoint;
      subvolumes = builtins.mapAttrs (_: subvolume: subvolume.mountpoint) volume.subvolumes;
    }) volumes;
  }
