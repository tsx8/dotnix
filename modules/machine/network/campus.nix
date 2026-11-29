{ inputs, ... }:
let
  topology = import ./topology.data.nix;
in
{
  dotnix.modules.nixos =
    { config, lib, ... }:
    {
      imports = [ inputs.buaa-login.nixosModules.default ];

      sops.secrets.buaa-login = { };

      services.buaa-login = {
        enable = true;
        credentialsFile = config.sops.secrets.buaa-login.path;
        interval = "15min";
        interface = topology.wan;
      };

      # Start at boot before dae without repeating the login on the upstream OnBootSec timer.
      systemd.services.buaa-login.wantedBy = lib.mkForce [ "multi-user.target" ];
      systemd.timers.buaa-login.timerConfig = lib.mkForce {
        Unit = "buaa-login.service";
        OnUnitInactiveSec = config.services.buaa-login.interval;
      };
    };
}
