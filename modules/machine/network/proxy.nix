{ inputs, ... }:
let
  topology = import ./topology.data.nix;
in
{
  dotnix.modules.nixos =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      imports = [ inputs.daeuniverse.nixosModules.dae ];

      sops.secrets = {
        dae-nodes = { };
        dae-node-ip = { };
      };

      sops.templates."dae.dae".content = ''
        global {
          lan_interface: ${topology.lan}
          wan_interface: ${topology.wan}
          # Per-connection diagnostics need debug or trace.
          log_level: trace
          allow_insecure: false
          auto_config_kernel_parameter: true
          dial_mode: domain
        }

        dns {
          ipversion_prefer: 4

          upstream {
            # Bootstrap the proxy via campus DNS; send the public plaintext resolver through the tunnel.
            buaadns: 'udp://${topology.campusDns}:53'
            googledns: 'tcp://8.8.8.8:53'
          }

          routing {
            request {
              # DoH discovery bypasses split DNS; ECH hides the name used for routing.
              qtype(https) -> reject
              # Campus DNS returns forged addresses or NXDOMAIN for some foreign domains.
              qname(geosite:geolocation-!cn) -> googledns
              fallback: buaadns
            }
            response {
              upstream(googledns) -> accept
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

        package = inputs.daeuniverse.packages.${pkgs.stdenv.hostPlatform.system}.dae-unstable;

        configFile = config.sops.templates."dae.dae".path;

        openFirewall.enable = false;
      };

      # OnSuccess would restart a manually stopped dae at every periodic login.
      systemd.services.dae = {
        wantedBy = lib.mkForce [ "multi-user.target" ];
        wants = [ "buaa-login.service" ];
        after = [ "buaa-login.service" ];
        serviceConfig.Restart = "on-failure";
      };
    };
}
