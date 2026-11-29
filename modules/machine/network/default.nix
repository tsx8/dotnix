{
  dotnix.modules.nixos =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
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

      # Start at boot before dae without repeating the login on the upstream OnBootSec timer.
      systemd.services.buaa-login.wantedBy = lib.mkForce [ "multi-user.target" ];
      systemd.timers.buaa-login.timerConfig = lib.mkForce {
        Unit = "buaa-login.service";
        OnUnitInactiveSec = config.services.buaa-login.interval;
      };

      systemd.services.dnsmasq.after = [ "systemd-networkd.service" ];
      systemd.services.hostapd.after = [ "systemd-networkd.service" ];

      # OnSuccess would restart a manually stopped dae at every periodic login.
      systemd.services.dae = {
        wants = [ "buaa-login.service" ];
        after = [ "buaa-login.service" ];
      };
    };
}
