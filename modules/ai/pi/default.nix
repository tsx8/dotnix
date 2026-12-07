{ inputs, ... }:
{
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
        shellEnvironment = import ../shell-environment/environment.nix {
          inherit lib;
          inherit (config) environment;
          inherit (config.security) wrapperDir;
          homeDirectory = user.home;
          stateHome = "${user.home}/.local/state";
          userName = user.name;
        };
      in
      {
        environment.systemPackages = [
          (pkgs.runCommand "pi-launcher" { nativeBuildInputs = [ pkgs.makeBinaryWrapper ]; } ''
            makeWrapper ${lib.getExe pi} "$out/bin/pi" \
              --unset BASH_ENV \
              --prefix PATH : ${lib.escapeShellArg "${
                lib.makeBinPath [
                  pkgs.bash
                  pkgs.bun
                ]
              }:${shellEnvironment.path}"}
          '')
        ];
      };
  };
}
