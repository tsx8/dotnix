{ inputs, ... }:
{
  imports = [ ./nix-mcp.nix ];

  flake.modules = {
    agent.pi = ./agent.nix;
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
          (pkgs.writeShellScriptBin "pi" ''
            export PATH="${
              lib.makeBinPath [
                pkgs.bash
                pkgs.bun
              ]
            }:${shellEnvironment.path}:$PATH"
            ${lib.concatStringsSep "\n" (
              lib.mapAttrsToList (
                name: value: "export ${name}=${lib.escapeShellArg value}"
              ) shellEnvironment.login
            )}
            exec ${pi}/bin/pi "$@"
          '')
        ];
      };
  };
}
