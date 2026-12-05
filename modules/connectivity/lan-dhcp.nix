{
  lib,
  lanAddress,
  lanInterface,
  ...
}:
let
  lanPrefix = lib.concatStringsSep "." (lib.take 3 (lib.splitString "." lanAddress));
in
{
  services.dnsmasq = {
    enable = true;
    resolveLocalQueries = false;

    settings = {
      interface = lanInterface;
      bind-dynamic = true;
      no-resolv = true;
      domain-needed = true;
      server = [ "127.0.0.53" ];
      dhcp-range = [ "${lanPrefix}.100,${lanPrefix}.254,12h" ];
      dhcp-option = [
        "option:router,${lanAddress}"
        "option:dns-server,${lanAddress}"
      ];
    };
  };

  systemd.services.dnsmasq.after = [ "systemd-networkd.service" ];
}
