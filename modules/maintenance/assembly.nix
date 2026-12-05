{ lib, ... }:
{
  options.dotnix = {
    host.userName = lib.mkOption { type = lib.types.singleLineStr; };
    modules = {
      nixos = lib.mkOption { type = lib.types.deferredModule; };
      home = lib.mkOption { type = lib.types.deferredModule; };
    };
  };
}
