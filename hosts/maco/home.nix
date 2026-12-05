modules:
{ config, lib, ... }:
let
  inherit (modules) homeManager;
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
    homeManager.obelisk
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

  home.stateVersion = "26.05";
  home.packages = lib.mkForce [ config.home.sessionVariablesPackage ];
}
