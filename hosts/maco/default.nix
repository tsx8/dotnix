{ config, inputs, ... }:
let
  hostName = "maco";
in
{
  imports = [ ./disko.nix ];

  flake.nixosConfigurations.${hostName} = inputs.nixpkgs.lib.nixosSystem {
    system = "x86_64-linux";
    modules = [
      (import ./configuration.nix {
        inherit inputs hostName;
        inherit (config.flake) modules;
        login = "tsxb";
      })
    ];
  };

  perSystem = { pkgs, ... }: {
    packages = {
      inherit (pkgs)
        age
        sops
        nixos-facter
        nixos-install
        ;
    };
  };
}
