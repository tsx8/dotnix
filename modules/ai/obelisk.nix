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

    agent.obeliskSkill =
      { pkgs, ... }:
      {
        skills.obelisk.source = "${
          inputs.obelisk.packages.${pkgs.stdenv.hostPlatform.system}.skill
        }/share/skills/obelisk/obelisk";
      };
  };
}
