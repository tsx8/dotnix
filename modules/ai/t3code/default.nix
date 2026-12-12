{
  config,
  inputs,
  ...
}:
let
  packagesFor = system: config.flake.packages.${system};
in
{
  perSystem =
    { pkgs, system, ... }:
    {
      packages.t3code-nightly = pkgs.callPackage ./package.nix {
        t3code = inputs.llm-agents.packages.${system}.t3code;
      };
    };

  flake.modules.nixos.t3code =
    { pkgs, ... }:
    let
      t3Pkg = (packagesFor pkgs.stdenv.hostPlatform.system).t3code-nightly;
    in
    {
      imports = [ config.flake.modules.nixos.projectEnvironment ];

      environment.systemPackages = [
        t3Pkg
        t3Pkg.desktop
      ];
    };

  flake.modules.homeManager.t3code =
    {
      config,
      lib,
      osConfig,
      pkgs,
      ...
    }:
    let
      t3Pkg = (packagesFor pkgs.stdenv.hostPlatform.system).t3code-nightly;
      inherit (import ../../project-environment/environment.nix) bashEnvEtc direnvVariables profilePath;
      servicePath = profilePath {
        inherit lib osConfig;
        homeDirectory = config.home.homeDirectory;
        stateHome = config.xdg.stateHome;
        userName = config.home.username;
      };
    in
    {
      programs.t3code = {
        enable = true;
        package = t3Pkg;
        mutableUserSettings = true;
        userSettings.enableProviderUpdateChecks = false;
        server.enable = true;
      };

      xdg.mimeApps.defaultApplications."x-scheme-handler/t3code" = "com.t3tools.T3Code.desktop";

      assertions = [
        {
          assertion =
            osConfig.programs.direnv.enable
            && osConfig.programs.direnv.nix-direnv.enable
            && (osConfig.environment.etc.${bashEnvEtc}.enable or false);
          message = "The T3 user service requires dotnix projectEnvironment on NixOS (included by nixos.t3code).";
        }
      ];

      # The user service can start before any login supplies the session environment.
      systemd.user.services.t3code.Service.Environment =
        lib.mapAttrsToList (name: value: "${name}=${value}") direnvVariables
        ++ [ "PATH=${servicePath}" ];

      home.activation.t3codeDesktopSettings = lib.hm.dag.entryAfter [ "linkGeneration" ] (
        lib.hm.generators.mkImpureConfigMerger {
          inherit pkgs;
          format = "json";
          empty = "{}";
          jqOperation = "$dynamic * $static";
          mode = "600";
          path = "${config.home.homeDirectory}/.t3/userdata/desktop-settings.json";
          staticSettings = (pkgs.formats.json { }).generate "t3code-desktop-settings" {
            localEnvironmentEnabled = false;
          };
        }
      );
    };
}
