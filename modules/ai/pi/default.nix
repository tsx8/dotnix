{ config, inputs, ... }:
let
  inherit (config.flake.modules.nixos) projectEnvironment;
in
{
  perSystem =
    {
      config,
      lib,
      pkgs,
      system,
      ...
    }:
    {
      packages.pi-model-catalog = pkgs.writeShellApplication {
        name = "pi-model-catalog";
        inheritPath = false;
        runtimeInputs = [
          pkgs.coreutils
          pkgs.diffutils
        ];
        runtimeEnv = {
          PI_MODEL_PROBE_EXE = lib.getExe inputs.llm-agents.packages.${system}.pi;
          PI_MODEL_PROBE_SNAPSHOT = "${./model-catalog.json}";
          PI_MODEL_PROBE_EXTENSION = "${./model-catalog.ts}";
        };
        text = builtins.readFile ./model-catalog.sh;
      };
      checks.pi-model-catalog = pkgs.runCommand "pi-model-catalog-check" { } ''
        ${lib.getExe config.packages.pi-model-catalog} check
        touch "$out"
      '';
    };

  flake.modules = {
    homeManager.pi = ./home.nix;

    nixos.pi =
      {
        config,
        lib,
        personalLogin,
        pkgs,
        ...
      }:
      let
        system = pkgs.stdenv.hostPlatform.system;
        pi = inputs.llm-agents.packages.${system}.pi;
        user = config.users.users.${personalLogin};
        inherit (import ../../project-environment/environment.nix) profilePath;
        loginPath = profilePath {
          inherit lib;
          osConfig = config;
          homeDirectory = user.home;
          stateHome = "${user.home}/.local/state";
          userName = user.name;
        };
      in
      {
        imports = [ projectEnvironment ];

        environment.systemPackages = [
          pkgs.wl-clipboard
          (pkgs.runCommand "pi-launcher" { nativeBuildInputs = [ pkgs.makeBinaryWrapper ]; } ''
            makeWrapper ${lib.getExe pi} "$out/bin/pi" \
              --unset BASH_ENV \
              --prefix PATH : ${lib.escapeShellArg "${
                lib.makeBinPath [
                  pkgs.bash
                  pkgs.bun
                ]
              }:${loginPath}"}
          '')
        ];
      };
  };
}
