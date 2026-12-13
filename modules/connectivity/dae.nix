daeuniverse:
{
  config,
  lib,
  pkgs,
  campusDns,
  lanInterface,
  wanInterface,
  ...
}:
{
  imports = [
    daeuniverse.nixosModules.dae
    ../../lib/agent/nixos-context.nix
  ];

  dotnix.agent.context = lib.mkIf config.services.dae.enable ''
    The declared dae configuration provides transparent proxying and split DNS. Absence of HTTP_PROXY does not imply a direct connection; this declaration does not prove current connectivity.
  '';

  sops.secrets = {
    dae-node-ip = { };
    dae-nodes = { };
  };

  sops.templates."dae.dae".reloadUnits = [ "dae.service" ];
  sops.templates."dae.dae".content = ''
    global {
      lan_interface: ${lanInterface}
      wan_interface: ${wanInterface}
      # Per-connection diagnostics need debug or trace.
      log_level: trace
      allow_insecure: false
      auto_config_kernel_parameter: true
      dial_mode: domain
    }

    dns {
      ipversion_prefer: 4
      # Cover gaps between requests without blocking on a proxied DNS refresh.
      optimistic_cache_ttl: 300

      upstream {
        # Bootstrap the proxy via campus DNS; send the public plaintext resolver through the tunnel.
        buaadns: 'udp://${campusDns}:53'
        # Cloudflare answered faster than 8.8.8.8 from the node (30 probes each), so it carries foreign names.
        cloudflaredns: 'tcp://1.1.1.1:53'
        googledns: 'tcp://8.8.8.8:53'
      }

      routing {
        request {
          # DoH discovery bypasses split DNS; ECH hides the name used for routing.
          qtype(https) -> reject
          ${lib.optionalString (!config.networking.enableIPv6) "qtype(aaaa) -> reject"}
          # Campus DNS returns forged addresses or NXDOMAIN for some foreign domains.
          qname(geosite:geolocation-!cn) -> cloudflaredns
          fallback: buaadns
        }
        response {
          upstream(cloudflaredns) -> accept
          ip(geoip:private) && !qname(geosite:cn) -> googledns
          fallback: accept
        }
      }
    }

    group {
      proxy {
        policy: fixed(0)
      }
    }

    routing {
      # A must_* rule on port 53 would bypass split DNS even for forged campus answers.
      pname(zerotier-one) -> direct
      # A proxied ping makes matchmaking choose servers near the exit instead of the player.
      l4proto(udp) && pname(cs2) -> direct
      dip(224.0.0.0/3) -> direct
      l4proto(udp) && dport(443) -> block
      # Routing the node through itself would loop.
      dip(${config.sops.placeholder.dae-node-ip}/32) -> direct
      dip(geoip:private) -> direct
      dip(geoip:cn) -> direct
      domain(geosite:cn) -> direct
      domain(suffix:dmit.io) -> direct
      fallback: proxy
    }
  ''
  + "\n"
  + config.sops.placeholder.dae-nodes;

  services.dae = {
    enable = true;
    package = daeuniverse.packages.${pkgs.stdenv.hostPlatform.system}.dae-unstable;
    configFile = config.sops.templates."dae.dae".path;
    openFirewall.enable = false;
  };
}
