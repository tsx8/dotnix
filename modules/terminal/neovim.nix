{
  flake.modules.nixos.neovim =
    { pkgs, ... }:
    {
      environment.systemPackages = [ pkgs.neovim ];

      environment.variables = {
        EDITOR = "nvim";
        VISUAL = "nvim";
      };
    };
}
