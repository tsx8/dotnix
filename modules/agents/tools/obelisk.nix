{ inputs, ... }:
{
  dotnix.modules.nixos =
    { pkgs, ... }:
    {
      environment.systemPackages = [
        inputs.obelisk.packages.${pkgs.stdenv.hostPlatform.system}.cli
      ];
    };
}
