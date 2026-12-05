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
    { personalLogin, pkgs, ... }:
    let
      t3Pkg = (packagesFor pkgs.stdenv.hostPlatform.system).t3code-nightly;
    in
    {
      environment.systemPackages = [
        t3Pkg
        t3Pkg.desktop
      ];
      # Linger serves the phone before KDE login and starts other user default.target units too.
      users.users.${personalLogin}.linger = true;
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
      shellEnvironment = import ../shell-environment/environment.nix {
        inherit lib;
        inherit (osConfig) environment;
        inherit (osConfig.security) wrapperDir;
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
        server = {
          enable = true;
          extraArgs = [
            "--lan"
            "--port"
            "3773"
            "--no-browser"
          ];
        };
      };

      xdg.mimeApps.defaultApplications."x-scheme-handler/t3code" = "com.t3tools.T3Code.desktop";

      systemd.user.services.t3code.Service.Environment =
        # With linger the unit starts at boot, before any login session: the
        # PAM/session environment (DIRENV_CONFIG included) is only imported
        # into the user manager at desktop login, and direnv never falls back
        # to /etc/direnv on its own.
        lib.mapAttrsToList (name: value: "${name}=${value}") shellEnvironment.login ++ [
          "PATH=${shellEnvironment.path}"
        ];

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
