link:
let
  local = kind: {
    "$local" = kind;
  };
  dmitCidr = "${link.dmitAddress}/32";
  macoCidr = "${link.macoAddress}/32";
  xrayName = "xray.service";
  xrayPort = 8443;
  xrayBin = "/usr/local/bin/xray";
  xrayConfig = "/etc/xray/config.json";
  wgName = "wg-maco";
  wgConfig = "/etc/wireguard/${wgName}.conf";
  systemd = "/etc/systemd/system";
  onFailure = "${xrayName}.d/10-onfailure.conf";
  unitFiles = [
    xrayName
    onFailure
    "node-alert@.service"
    "node-boot-audit.service"
    "node-health.service"
    "node-health.timer"
  ];
  unit = name: unitFileState: liveStates: {
    fragment = "${systemd}/${name}";
    inherit unitFileState liveStates;
  };
in
{
  xray = {
    unit = xrayName;
    version = "26.7.28";
    binarySha256 = "64d46afb80adea1bf97a0d467e83f4a9ac1ebd0995891e84bca3f1a1d1affb1d";
    port = xrayPort;
    binary = xrayBin;
    argv = [
      xrayBin
      "run"
      "-c"
      xrayConfig
    ];
  };
  wg = {
    interface = wgName;
    port = link.dmitPort;
    address = dmitCidr;
    peer = macoCidr;
  };
  firewall = {
    interface = "eth0";
    defaults = "Default: deny (incoming), allow (outgoing), disabled (routed)";
  };
  units = {
    ${xrayName} = (unit xrayName "enabled" [ "active" ]) // {
      dropIns = [ "${systemd}/${onFailure}" ];
    };
    "wg-quick@${wgName}.service" = {
      fragment = "/usr/lib/systemd/system/wg-quick@.service";
      unitFileState = "enabled";
      liveStates = [ "active" ];
    };
    "node-alert@xray.service" = unit "node-alert@.service" "static" [
      "inactive"
      "activating"
    ];
    "node-boot-audit.service" = unit "node-boot-audit.service" "enabled" [ "inactive" ];
    "node-health.service" = unit "node-health.service" "static" [
      "inactive"
      "activating"
    ];
    "node-health.timer" = unit "node-health.timer" "enabled" [ "active" ];
  };
  files =
    builtins.listToAttrs (
      map (name: {
        name = "${systemd}/${name}";
        value = {
          kind = "unit";
          text = builtins.readFile (./units + "/${name}");
        };
      }) unitFiles
    )
    // {
      ${xrayConfig} = {
        kind = "xray";
        template = {
          log.loglevel = "warning";
          inbounds = [
            {
              listen = "0.0.0.0";
              port = xrayPort;
              protocol = "vless";
              settings = {
                decryption = "none";
                clients = [
                  {
                    id = local "uuid";
                    flow = "xtls-rprx-vision";
                  }
                ];
              };
              streamSettings = {
                network = "raw";
                security = "reality";
                realitySettings = {
                  dest = local "string";
                  serverNames = [ (local "string") ];
                  privateKey = local "reality-key";
                  shortIds = [ (local "short-id") ];
                  minClientVer = "0.0.0";
                };
              };
            }
          ];
          outbounds = [
            {
              protocol = "freedom";
              settings.finalRules = [
                {
                  action = "allow";
                  ip = [ macoCidr ];
                }
              ];
            }
          ];
        };
      };
      ${wgConfig} = {
        kind = "wg";
        template = {
          Interface = {
            Address = dmitCidr;
            ListenPort = link.dmitPort;
            PrivateKey = local "wg-key";
          };
          Peer = {
            PublicKey = local "wg-key";
            AllowedIPs = macoCidr;
          };
        };
      };
      "/usr/local/lib/nodewd/nodewd.py".kind = "script";
      "/etc/nodewd/nodewd.conf" = {
        kind = "nodewd";
        template = {
          disk_warn = 85;
          disk_crit = 92;
          inode_warn = 85;
          mem_avail_min = 200;
          swap_free_min = 100;
          psi_full = 10;
          conntrack_pct = 80;
          strikes = 3;
          restart_burst = 6;
          service = xrayName;
          port = xrayPort;
          ntfy_topic = local "optional-string";
          healthcheck_url = local "optional-string";
        };
      };
    };
}
