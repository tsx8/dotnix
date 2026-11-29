{
  dotnix.modules.nixos =
    { pkgs, ... }:
    {
      environment.systemPackages = [
        (pkgs.google-chrome.override {
          commandLineArgs = [
            # libsecret, not the native kwallet backend: T3's import reads the key through the Secret
            # Service as well, which KDE's ksecretd (unlocked at login by pam_kwallet) provides.
            "--password-store=gnome-libsecret"
            "--ozone-platform-hint=auto"
            "--enable-wayland-ime=true"
          ];
        })
      ];

      programs.chromium = {
        enable = true;
        extensions = [
          "bdiifdefkgmcblbcghdlonllpjhhjgof"
          "onnepejgdiojhiflfoemillegpgpabdm"
          "dhdgffkkebhmkfjojejmpbldmpobfkfo"
        ];
      };
    };

  dotnix.modules.home = {
    xdg.mimeApps = {
      enable = true;

      defaultApplications = {
        "text/html" = "google-chrome.desktop";
        "x-scheme-handler/http" = "google-chrome.desktop";
        "x-scheme-handler/https" = "google-chrome.desktop";
        "x-scheme-handler/clash" = "flclash-url-handler.desktop";
        "x-scheme-handler/clashmeta" = "flclash-url-handler.desktop";
        "x-scheme-handler/flclash" = "flclash-url-handler.desktop";
        "x-scheme-handler/t3code" = "com.t3tools.T3Code.desktop";
        "x-scheme-handler/zcode" = "zcode.desktop";
        "x-scheme-handler/codex" = "chatgpt.desktop";
      };
      associations.added = {
        "text/html" = "google-chrome.desktop";
        "x-scheme-handler/codex" = "chatgpt.desktop";
        "x-scheme-handler/http" = "google-chrome.desktop";
        "x-scheme-handler/https" = "google-chrome.desktop";
        "x-scheme-handler/zcode" = "zcode.desktop";
      };
    };
    # KDE rewrites this file at login, turning the link into a regular file that fails the
    # next activation; the declared associations take it back instead.
    xdg.configFile."mimeapps.list".force = true;
  };
}
