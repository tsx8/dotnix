{
  perSystem =
    { pkgs, ... }:
    {
      packages.dmit-export = pkgs.callPackage ../../packages/dmit-export/package.nix {
        policy = import ./policy.nix (import ../../links/maco-dmit.data.nix);
        nodewd = ./nodewd.py;
      };
    };
}
