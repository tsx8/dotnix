{ config, ... }:
{
  flake.modules.nixos.piliplus = { pkgs, ... }: {
    environment.systemPackages = [ config.flake.packages.${pkgs.stdenv.hostPlatform.system}.piliplus ];
  };

  perSystem = { pkgs, ... }: {
    packages.piliplus = pkgs.callPackage ./package.nix { };
  };
}
