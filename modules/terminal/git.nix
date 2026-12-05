{
  flake.modules.nixos.git = { pkgs, ... }: {
    environment.systemPackages = with pkgs; [
      git
      gh
    ];
  };
  flake.modules.homeManager.git = {
    programs.git = {
      enable = true;
      package = null;

      settings = {
        user = {
          name = "tsx8";
          email = "tangsongxiaoba@163.com";
        };

        credential."https://github.com".helper = "!gh auth git-credential";
      };
    };
  };
}
