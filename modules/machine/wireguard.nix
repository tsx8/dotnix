let
  link = import ../../links/maco-dmit.data.nix;
in
{
  dotnix.modules.nixos =
    { config, ... }:
    {
      sops.secrets.wg-dmit-private-key = { };

      sops.templates."wg-dmit.conf" = {
        owner = "root";
        mode = "0400";
        restartUnits = [ "wg-quick-wg-dmit.service" ];
        content = ''
          [Interface]
          Address = ${link.macoAddress}/32
          PrivateKey = ${config.sops.placeholder.wg-dmit-private-key}

          [Peer]
          PublicKey = jjjUwGA2durYXynhai54fYkToFFUT5YawRFZaPHNqSw=
          Endpoint = ${config.sops.placeholder.dae-node-ip}:${toString link.dmitPort}
          AllowedIPs = ${link.dmitAddress}/32
          PersistentKeepalive = 25
        '';
      };

      networking.wg-quick.interfaces.wg-dmit.configFile = config.sops.templates."wg-dmit.conf".path;
    };
}
