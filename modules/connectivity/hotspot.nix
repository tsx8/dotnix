{
  config,
  lanInterface,
  wifiInterface,
  ...
}:
{
  sops.secrets.wifi-hotspot-password = { };

  services.hostapd = {
    enable = true;
    radios.${wifiInterface} = {
      band = "5g";
      channel = 149;
      countryCode = "CN";

      settings = {
        bridge = lanInterface;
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

      networks.${wifiInterface} = {
        ssid = config.networking.hostName;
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
}
