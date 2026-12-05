{ config, inputs, ... }:
let
  hostName = "maco";
  login = "tsxb";
in
{
  imports = [ ./disko.nix ];

  dotnix.host.userName = login;

  flake.nixosConfigurations.${hostName} = inputs.nixpkgs.lib.nixosSystem {
    system = "x86_64-linux";
    modules = [
      (import ./configuration.nix {
        inherit inputs hostName login;
        inherit (config.flake) modules;
        legacy = config.dotnix.modules;
      })
    ];
  };

  perSystem = { pkgs, ... }: {
    packages = { inherit (pkgs) age sops nixos-facter; };
  };
}
