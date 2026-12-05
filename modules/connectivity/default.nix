{ inputs, ... }:
{
  flake.modules.nixos = {
    daeProxy = import ./dae.nix inputs.daeuniverse;
    lanDhcp = ./lan-dhcp.nix;
    wifiHotspot = ./hotspot.nix;
    macoDmitWireGuard = ./maco-dmit/wireguard.nix;
  };
}
