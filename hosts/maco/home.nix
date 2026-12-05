_:
{ config, lib, ... }:
{
  home.stateVersion = "26.05";
  home.packages = lib.mkForce [ config.home.sessionVariablesPackage ];
}
