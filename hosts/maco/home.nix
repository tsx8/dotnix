homeManager:
{
  agent,
  config,
  lib,
  ...
}:
{
  imports = [
    homeManager.terminalSession
    homeManager.rimeInputMethod
    homeManager.zed
    homeManager.kitty
    homeManager.git
    homeManager.desktopMimeApps
    homeManager.t3code
    homeManager.pi
  ];

  programs.t3code.server.extraArgs = [
    "--lan"
    "--port"
    "3773"
    "--no-browser"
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

  home.file = lib.mapAttrs' (
    name: skill: lib.nameValuePair ".agents/skills/${name}" { inherit (skill) source; }
  ) agent.skills;
  home.stateVersion = "26.05";
  home.packages = lib.mkForce [ config.home.sessionVariablesPackage ];
  # With no user packages there are no man pages for mandb to index.
  programs.man.generateCaches = false;
}
