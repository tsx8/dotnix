{
  inputs,
  hostName,
  login,
  modules,
}:
{ config, pkgs, ... }:
let
  inherit (modules) agent nixos;
  piFiles =
    (import ../../lib/agent/eval.nix {
      inherit pkgs;
      specialArgs.deepseekKeyFile = config.sops.secrets.deepseek-search.path;
      modules = [
        agent.pi
        agent.piMcpDeepseekSearch
        agent.piMcpDotnix
        agent.piMcpNixos
        agent.piMcpRea
      ];
    }).config.agent.build;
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
    nixos.wemeet
    nixos.wechat
    nixos.simpleLive
    nixos.qqmusic
    nixos.piliplus
    nixos.neovim
    nixos.kitty
    nixos.git
    nixos.feishu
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
    nixos.rea
    nixos.obelisk
    nixos.deepseekSearch
    nixos.t3code
    nixos.pi
    nixos.agentShell
  ];

  networking.hostName = hostName;
  _module.args = {
    personalLogin = login;
    storageLayout = import ./disks.nix;
  };

  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = false;
    users.${login} = {
      imports = [ (import ./home.nix modules.homeManager) ];
      _module.args = { inherit piFiles; };
    };
  };
}
