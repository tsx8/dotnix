{
  inputs,
  hostName,
  login,
  modules,
}:
{ config, pkgs, ... }:
let
  inherit (modules) nixos;
  agent = import ../../lib/agent/eval.nix {
    inherit pkgs;
    modules = [
      (import ./agent.nix modules.agent)
      { context = config.dotnix.agent.context; }
    ];
    specialArgs.deepseekKeyFile = config.sops.secrets.deepseek-search.path;
  };
in
{
  # Import order is observable in the merged environment.systemPackages list.
  imports = [
    nixos.terminalSession
    nixos.gamingZeroTier
    nixos.steam
    nixos.plasmaSession
    nixos.desktopKeyboard
    nixos.rimeInputMethod
    nixos.zed
    nixos.desktopAppPackages
    nixos.neovim
    nixos.kitty
    nixos.git
    nixos.chrome
    inputs.home-manager.nixosModules.home-manager
    nixos.macoDmitWireGuard
    nixos.btrfsStorage
    nixos.btrfsBackup
    nixos.daeProxy
    nixos.lanDhcp
    nixos.wifiHotspot
    ./network.nix
    nixos.campusLogin
    ./identity.nix
    inputs.sops-nix.nixosModules.sops
    ./base.nix
    ../../lib/agent/nixos-context.nix
    nixos.rea
    nixos.obelisk
    nixos.deepseekSearch
    nixos.t3code
    nixos.pi
  ];

  networking.hostName = hostName;
  # Linger serves the phone before KDE login and starts other user default.target units too.
  users.users.${login}.linger = true;
  _module.args = {
    personalLogin = login;
    storageLayout = import ./disks.nix;
  };

  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = false;
    users.${login} = {
      imports = [ (import ./home.nix modules.homeManager) ];
      _module.args = { inherit agent; };
    };
  };
}
