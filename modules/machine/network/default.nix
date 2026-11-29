{
  dotnix.modules.nixos =
    { pkgs, ... }:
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
    };
}
