{ config, ... }:
{
  perSystem = { pkgs, ... }: {
    packages.env-inspect = pkgs.callPackage ./package.nix { };
  };

  flake.modules = {
    nixos.envInspect = { pkgs, ... }: {
      environment.systemPackages = [
        config.flake.packages.${pkgs.stdenv.hostPlatform.system}.env-inspect
      ];
    };

    agent.environmentAwareness.skills.environment-awareness.source = ./environment-awareness;
  };
}
