{
  perSystem =
    { pkgs, ... }:
    {
      packages.dmit-export = pkgs.callPackage ./export/package.nix {
        policy = import ./policy.nix (import ../../modules/connectivity/maco-dmit/link.data.nix);
        nodewd = ./nodewd.py;
      };
    };
}
