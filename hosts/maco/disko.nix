{
  flake.diskoConfigurations = builtins.mapAttrs (role: disk: {
    disko.devices.disk.${role} = disk;
  }) (import ./disks.nix).disk;
}
