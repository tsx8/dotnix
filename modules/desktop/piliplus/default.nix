{
  perSystem = { pkgs, ... }: {
    packages.piliplus = pkgs.callPackage ./package.nix { };
  };
}
