let
  topology = import ./topology.data.nix;
in
{
  dotnix.modules.nixos =
    { config, ... }:
    {
      sops.secrets.wifi-hotspot-password = { };

      services.hostapd = {
        enable = true;

        radios.${topology.wifi} = {
          band = "5g";
          channel = 149;
          countryCode = "CN";

          settings = {
            bridge = topology.lan;
            vht_oper_centr_freq_seg0_idx = 155;
            he_oper_centr_freq_seg0_idx = 155;
            eht_oper_centr_freq_seg0_idx = 155;
          };

          wifi4 = {
            enable = true;
            capabilities = [
              "HT40+"
              "SHORT-GI-20"
              "SHORT-GI-40"
            ];
          };
          wifi5 = {
            enable = true;
            operatingChannelWidth = "80";
          };
          wifi6 = {
            enable = true;
            operatingChannelWidth = "80";
          };
          wifi7 = {
            enable = true;
            operatingChannelWidth = "80";
          };

          networks.${topology.wifi} = {
            ssid = "maco";
            authentication = {
              mode = "wpa3-sae";
              saePasswords = [
                { passwordFile = config.sops.secrets.wifi-hotspot-password.path; }
              ];
            };
          };
        };
      };

      systemd.services.hostapd.after = [ "systemd-networkd.service" ];
    };
}
