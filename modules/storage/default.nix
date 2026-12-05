{ inputs, ... }:
{
  flake.modules.nixos = {
    btrfsStorage =
      { lib, storageLayout, ... }:
      let
        hasData = storageLayout.disk ? data;
      in
      {
        imports = [ inputs.disko.nixosModules.disko ];
        disko.devices = { inherit (storageLayout) disk; };

        services.btrfs.autoScrub = {
          enable = true;
          fileSystems = [ "/" ] ++ lib.optional hasData "/data";
        };

        # Unmounted placeholders must not accept user data meant for another filesystem.
        systemd.tmpfiles.rules = [
          "d /mnt/btrfs 0700 root root -"
        ]
        ++ lib.mapAttrsToList (_: volume: "d ${volume.mount} 0700 root root -") storageLayout.volumes
        ++ lib.optionals hasData (
          map (path: "d ${path} 0755 root root -") (builtins.attrValues storageLayout.volumes.data.subvolumes)
        );
      };

    btrfsBackup = import ./backup;
  };

  perSystem = { inputs', ... }: {
    packages.disko = inputs'.disko.packages.default;
  };
}
