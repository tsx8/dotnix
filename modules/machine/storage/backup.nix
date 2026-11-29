{
  dotnix.modules.nixos =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      layout = import ./layout.data.nix;
      sourceVolume = layout.volumes.system;
      targetVolume = layout.volumes.data;
      subvolumeAt =
        path:
        lib.head (
          lib.attrNames (lib.filterAttrs (_: mountpoint: mountpoint == path) sourceVolume.subvolumes)
        );
      backups =
        map
          (path: rec {
            inherit path;
            subvolume = subvolumeAt path;
            name = lib.removePrefix "@" subvolume;
          })
          [
            "/"
            "/home"
          ];
      dataPath = lib.head (builtins.attrValues targetVolume.subvolumes);
      targetDirectory = "${targetVolume.mount}/backups/${config.networking.hostName}";
      btrbkConfig = pkgs.writeText "btrbk-maco.conf" ''
        backend btrfs-progs
        timestamp_format long-iso
        snapshot_dir snapshots
        snapshot_create always
        snapshot_preserve_min latest
        snapshot_preserve no
        target_preserve_min latest
        target_preserve 7d
        incremental yes

        volume ${sourceVolume.mount}
        ${lib.concatStringsSep "\n" (
          map (
            backup:
            "  subvolume ${backup.subvolume}\n    snapshot_name ${backup.name}\n    target ${targetDirectory}"
          ) backups
        )}
      '';
      settings = pkgs.writeText "backup-disks.json" (
        builtins.toJSON {
          source = {
            disk = config.disko.devices.disk.system.device;
            device = config.fileSystems.${sourceVolume.mount}.device;
            inherit (sourceVolume) mount;
          };
          target = {
            disk = config.disko.devices.disk.data.device;
            device = config.fileSystems.${dataPath}.device;
            inherit (targetVolume) mount;
            directory = targetDirectory;
          };
          timezone = config.time.timeZone;
          btrbkConfig = toString btrbkConfig;
          inherit backups;
          data = {
            path = dataPath;
            subvolume = lib.head (lib.attrNames targetVolume.subvolumes);
          };
        }
      );
      backupDisks = pkgs.writeShellApplication {
        name = "backup-disks";
        runtimeEnv.TZDIR = "${pkgs.tzdata}/share/zoneinfo";
        runtimeInputs = [
          pkgs.python3
          pkgs.btrbk
          pkgs.btrfs-progs
          pkgs.util-linux
          pkgs.coreutils
        ];
        text = ''
          exec python3 -I ${./backup.py} ${settings} "$@"
        '';
      };
    in
    lib.mkIf (config.disko.devices.disk ? data) {
      environment.systemPackages = [ backupDisks ];
    };
}
