let
  topology = import ./topology.data.nix;
in
{
  dotnix.modules.nixos =
    { pkgs, ... }:
    {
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

      systemd.services.network-ring-tuning = {
        description = "Raise eno1 ring buffers";
        after = [ "sys-subsystem-net-devices-${topology.wan}.device" ];
        requires = [ "sys-subsystem-net-devices-${topology.wan}.device" ];
        before = [ "dae.service" ];
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        script = "${pkgs.ethtool}/bin/ethtool -G ${topology.wan} rx 4096 tx 4096";
      };

      systemd.network.networks."30-${topology.wan}" = {
        matchConfig.Name = topology.wan;
        networkConfig = {
          DHCP = "ipv4";
          LinkLocalAddressing = "ipv4";
        };
      };
    };
}
