{ config, ... }:
{
  imports = [
    ./chrome.nix
    ./input-method
    ./keyboard.nix
    ./mime-apps.nix
    ./piliplus
    ./session.nix
    ./simple-live
    ./zed
  ];

  flake.modules.nixos.desktopAppPackages =
    { pkgs, ... }:
    let
      local = config.flake.packages.${pkgs.stdenv.hostPlatform.system};
    in
    {
      environment.systemPackages = [
        pkgs.feishu
        local.piliplus
        pkgs.qqmusic
        local.simple-live-app
        pkgs.wechat
        pkgs.wemeet
      ];
    };
}
