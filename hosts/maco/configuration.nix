{
  inputs,
  hostName,
  login,
  modules,
  legacy,
}:
{
  # Import order is observable in the merged environment.systemPackages list.
  imports = [
    legacy.nixos
    inputs.home-manager.nixosModules.home-manager
    ./identity.nix
    inputs.sops-nix.nixosModules.sops
    ./base.nix
  ];

  networking.hostName = hostName;
  _module.args.personalLogin = login;

  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = false;
    users.${login}.imports = [
      (import ./home.nix modules)
      legacy.home
    ];
  };
}
