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
  ];

  home.stateVersion = "26.05";
  home.packages = lib.mkForce [ config.home.sessionVariablesPackage ];
}
