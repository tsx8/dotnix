{
  flake.modules.nixos.zed =
    { lib, pkgs, ... }:
    {
      environment.systemPackages = [
        pkgs.zed-editor
        (pkgs.writeShellScriptBin "zed" ''exec ${lib.getExe pkgs.zed-editor} "$@"'')
      ];
    };

  flake.modules.homeManager.zed = {
    programs.zed-editor = {
      enable = true;
      package = null;
      userSettings = builtins.fromJSON (builtins.readFile ./settings.json);
      userKeymaps = builtins.fromJSON (builtins.readFile ./keymap.json);
    };
  };
}
