{
  dotnix.modules.nixos =
    { pkgs, ... }:
    {
      environment.systemPackages = [
        (pkgs.google-chrome.override {
          commandLineArgs = [
            # T3 reads the cookie key from the Secret Service; left alone, Chrome on KDE keeps it behind the portal.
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

      # Chrome's cookie key lives in the login keyring; unlocking it at login keeps Chrome and T3 prompt-free.
      services.gnome.gnome-keyring.enable = true;
      security.pam.services.sddm.enableGnomeKeyring = true;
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
        "x-scheme-handler/codex" = "chatgpt.desktop";
        "x-scheme-handler/zcode" = "zcode.desktop";
      };
    };
  };
}
