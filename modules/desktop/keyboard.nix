{
  flake.modules.nixos.desktopKeyboard =
    { pkgs, ... }:
    {
      services.kanata = {
        enable = true;
        keyboards.capslock = {
          # Preserve ordering when typing immediately after the language-switch tap.
          extraDefCfg = "process-unmapped-keys yes";
          # Layers track our CapsLock pulses only; restart the service with CapsLock off.
          config = ''
            (defsrc caps)
            (deflayer base
              (tap-hold 0 500 (macro C-spc) (multi (macro caps) (layer-switch caps-on))))
            (deflayer caps-on
              (tap-hold 0 500
                (multi (macro caps) (layer-switch base))
                (multi (macro caps C-f24) (layer-switch base))))
          '';
        };
      };

      # kanata exits when a device vanishes mid-registration (jtroo/kanata#1683) and the module's unit never restarts.
      systemd.services."kanata-capslock".serviceConfig = {
        Restart = "on-failure";
        RestartSec = 3;
      };

      # Existing uaccess ACLs can leave group::--- even after udev applies MODE=0660.
      system.activationScripts.kanata-uinput-acl = {
        deps = [ "users" ];
        text = ''
          if [ -c /dev/uinput ]; then
            ${pkgs.acl}/bin/setfacl -m g:uinput:rw- /dev/uinput
          fi
        '';
      };
    };
}
