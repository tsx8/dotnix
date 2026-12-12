{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (import ./environment.nix) bashEnvEtc;
in
{
  programs.direnv = {
    enable = true;
    nix-direnv.enable = true;
  };

  environment.etc.${bashEnvEtc}.text =
    builtins.replaceStrings
      [ "@direnv@" "@jq@" ]
      [ (lib.getExe config.programs.direnv.package) (lib.getExe pkgs.jq) ]
      (builtins.readFile ./bash-env.sh);
}
