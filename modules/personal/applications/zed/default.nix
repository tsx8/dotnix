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
    programs.zed-editor = {
      enable = true;
      package = null;
      userSettings = builtins.fromJSON (builtins.readFile ./settings.json);
      userKeymaps = builtins.fromJSON (builtins.readFile ./keymap.json);
    };
  };
}
