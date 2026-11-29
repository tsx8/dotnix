{ config, ... }:
{
  dotnix.modules.nixos = {
    sops.secrets.deepseek-search = {
      owner = config.dotnix.host.userName;
      mode = "0400";
    };
  };
}
