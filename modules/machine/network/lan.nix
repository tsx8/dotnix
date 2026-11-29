let
  topology = import ./topology.data.nix;
in
{
  dotnix.modules.nixos =
    { lib, ... }:
    let
      lanPrefix = lib.concatStringsSep "." (lib.take 3 (lib.splitString "." topology.lanAddress));
    in
    {
      services.dnsmasq = {
        enable = true;

        resolveLocalQueries = false;

        settings = {
          interface = topology.lan;
          bind-dynamic = true;
          no-resolv = true;

          domain-needed = true;

          server = [ "127.0.0.53" ];

          dhcp-range = [ "${lanPrefix}.100,${lanPrefix}.254,12h" ];
          dhcp-option = [
            "option:router,${topology.lanAddress}"
            "option:dns-server,${topology.lanAddress}"
          ];
        };
      };

      systemd.network.netdevs.${topology.lan} = {
        netdevConfig = {
          Name = topology.lan;
          Kind = "bridge";
        };
      };

      systemd.network.networks."30-${topology.lan}" = {
        matchConfig.Name = topology.lan;
        address = [ "${topology.lanAddress}/24" ];
        networkConfig = {
          IPMasquerade = "ipv4";
          IPv4Forwarding = true;
          LinkLocalAddressing = "ipv4";
        };
      };

      systemd.network.networks."40-${topology.lanPort}" = {
        matchConfig.Name = topology.lanPort;

        networkConfig = {
          Bridge = topology.lan;
          LinkLocalAddressing = false;
        };
      };

      systemd.network.wait-online.ignoredInterfaces = [
        topology.lanPort
        topology.lan
      ];
    };
}
