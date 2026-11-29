{ inputs, ... }:
let
  topology = import ./topology.data.nix;
in
{
  dotnix.modules.nixos =
    { config, ... }:
    {
      imports = [ inputs.buaa-login.nixosModules.default ];

      sops.secrets.buaa-login = { };

      services.buaa-login = {
        enable = true;
        credentialsFile = config.sops.secrets.buaa-login.path;
        interval = "15min";
        interface = topology.wan;
      };
    };
}
