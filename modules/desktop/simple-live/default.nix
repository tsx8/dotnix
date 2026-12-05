{ inputs, ... }:
{
  perSystem = { pkgs, ... }: {
    packages.simple-live-app = pkgs.callPackage ./package.nix {
      appSrc = inputs.simple-live-app;
    };
  };
}
