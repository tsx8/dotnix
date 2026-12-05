{
  flake.modules.nixos.chrome =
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
}
