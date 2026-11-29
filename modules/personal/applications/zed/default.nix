{ lib, ... }:
{
  dotnix.modules.nixos =
    { pkgs, ... }:
    {
      environment.systemPackages = [
        pkgs.zed-editor
        (pkgs.writeShellScriptBin "zed" ''exec ${lib.getExe pkgs.zed-editor} "$@"'')
      ];
    };

  dotnix.modules.home = {
    xdg.configFile."zed/settings.json".source = ./settings.json;
    xdg.configFile."zed/keymap.json".source = ./keymap.json;
  };
}
