{ config, ... }:
{
  imports = [
    ./chrome.nix
    ./input-method
    ./keyboard.nix
    ./mime-apps.nix
    ./session.nix
    ./simple-live
    ./zed
  ];

  perSystem =
    { pkgs, ... }:
    let
      inherit (pkgs) piliplus;
    in
    {
      packages.piliplus = pkgs.symlinkJoin {
        inherit (piliplus) pname version meta;
        paths = [ piliplus ];
        nativeBuildInputs = [ pkgs.makeWrapper ];

        postBuild = ''
          rm "$out/bin/piliplus" "$out/share/applications/piliplus.desktop"
          # WebKitGTK needs a GIO TLS backend even outside GNOME sessions.
          makeWrapper ${piliplus}/bin/piliplus "$out/bin/piliplus" \
            --prefix GIO_EXTRA_MODULES : ${pkgs.glib-networking}/lib/gio/modules
          install -m644 ${piliplus.src}/assets/linux/com.example.piliplus.desktop \
            "$out/share/applications/piliplus.desktop"
        '';
      };
    };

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
