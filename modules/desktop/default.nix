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

  flake.modules.nixos = {
    feishu = { pkgs, ... }: { environment.systemPackages = [ pkgs.feishu ]; };
    qqmusic = { pkgs, ... }: { environment.systemPackages = [ pkgs.qqmusic ]; };
    wechat = { pkgs, ... }: { environment.systemPackages = [ pkgs.wechat ]; };
    wemeet = { pkgs, ... }: { environment.systemPackages = [ pkgs.wemeet ]; };
  };
}
