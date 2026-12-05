modules:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (modules) homeManager;
  piBuild =
    (import ../../lib/agent/eval.nix {
      inherit pkgs;
      modules = [ modules.agent.pi ];
    }).config.agent.build;
in
{
  imports = [
    homeManager.terminalSession
    homeManager.rimeInputMethod
    homeManager.zed
    homeManager.kitty
    homeManager.git
    homeManager.desktopMimeApps
    homeManager.rea
    homeManager.t3code
    homeManager.pi
    homeManager.obelisk
    homeManager.piMcpDeepseekSearch
    homeManager.piMcpDotnix
    homeManager.piMcpNixos
    homeManager.piMcpRea
  ];

  programs.t3code.userSettings.providerInstances = {
    pi = {
      driver = "pi";
      enabled = true;
      config = {
        enabled = true;
        binaryPath = "/run/current-system/sw/bin/pi";
      };
    };
    codex = {
      driver = "codex";
      enabled = false;
    };
    claudeAgent = {
      driver = "claudeAgent";
      enabled = false;
    };
  };

  _module.args = { inherit (piBuild) piModels piDeclaredSettings; };
  home.stateVersion = "26.05";
  home.packages = lib.mkForce [ config.home.sessionVariablesPackage ];
}
