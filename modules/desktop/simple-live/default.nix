{ config, inputs, ... }:
{
  flake.modules.nixos.simpleLive = { pkgs, ... }: {
    environment.systemPackages = [
      config.flake.packages.${pkgs.stdenv.hostPlatform.system}.simple-live-app
    ];
  };

  perSystem = { pkgs, ... }: {
    packages.simple-live-app = pkgs.callPackage ./package.nix {
      appSrc = inputs.simple-live-app;
    };
  };
}
