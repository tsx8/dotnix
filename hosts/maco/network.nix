{
  config,
  lib,
  pkgs,
  ...
}:
let
  net = import ./network.data.nix;
  proxyWithCampusLogin =
    (config.services.dae.enable or false) && (config.services.buaa-login.enable or false);
in
{
  _module.args = {
    wanInterface = net.wan;
    lanInterface = net.lan;
    wifiInterface = net.wifi;
    inherit (net) lanAddress campusDns;
  };

  hardware.facter.detected.dhcp.enable = false;
  environment.systemPackages = [ pkgs.iw ];
  networking = {
    useNetworkd = true;
    useDHCP = false;
    enableIPv6 = false;
    firewall.enable = false;
  };
  services.resolved = {
    enable = true;
    settings.Resolve = {
      LLMNR = false;
      MulticastDNS = false;
    };
  };

  # Tune for the high-delay, reordering uplink; the default eno1 RX ring also drops bursts.
  boot.kernelModules = [ "tcp_bbr" ];
  boot.kernel.sysctl = {
    "net.ipv4.tcp_congestion_control" = "bbr";
    "net.ipv4.tcp_mtu_probing" = 1;
    "net.ipv4.tcp_slow_start_after_idle" = 0;
    "net.ipv4.tcp_tw_reuse" = 1;
    "net.ipv4.tcp_fastopen" = 3;
    "net.core.netdev_max_backlog" = 16384;
    "net.core.rmem_max" = 33554432;
    "net.core.wmem_max" = 16777216;
    "net.ipv4.tcp_rmem" = "4096 131072 33554432";
    "net.ipv4.tcp_wmem" = "4096 262144 16777216";
  };

  systemd.network = {
    links."10-${net.wan}" = {
      matchConfig.OriginalName = net.wan;
      linkConfig = {
        RxBufferSize = 4096;
        TxBufferSize = 4096;
      };
    };

    netdevs.${net.lan}.netdevConfig = {
      Name = net.lan;
      Kind = "bridge";
    };

    networks = {
      "30-${net.wan}" = {
        matchConfig.Name = net.wan;
        networkConfig = {
          DHCP = "ipv4";
          LinkLocalAddressing = "ipv4";
        };
      };

      "30-${net.lan}" = {
        matchConfig.Name = net.lan;
        address = [ "${net.lanAddress}/24" ];
        networkConfig = {
          IPMasquerade = "ipv4";
          IPv4Forwarding = true;
          LinkLocalAddressing = "ipv4";
        };
      };

      "40-${net.lanPort}" = {
        matchConfig.Name = net.lanPort;
        networkConfig = {
          Bridge = net.lan;
          LinkLocalAddressing = false;
        };
      };
    };

    wait-online.ignoredInterfaces = [
      net.lanPort
      net.lan
    ];
  };

  systemd.services = lib.mkIf proxyWithCampusLogin {
    # OnSuccess would restart a manually stopped dae at every periodic login.
    dae = {
      wants = [ "buaa-login.service" ];
      after = [ "buaa-login.service" ];
    };
  };
}
