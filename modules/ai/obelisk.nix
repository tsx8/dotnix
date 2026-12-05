{ inputs, ... }:
{
  flake.modules = {
    nixos.obelisk =
      { pkgs, ... }:
      {
        environment.systemPackages = [
          inputs.obelisk.packages.${pkgs.stdenv.hostPlatform.system}.cli
        ];
      };

    homeManager.obelisk =
      { pkgs, ... }:
      {
        home.file.".agents/skills/obelisk".source = "${
          inputs.obelisk.packages.${pkgs.stdenv.hostPlatform.system}.skill
        }/share/skills/obelisk/obelisk";
      };
  };
}
