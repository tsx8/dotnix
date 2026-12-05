{ config, inputs, ... }:
{
  perSystem =
    { pkgs, ... }:
    let
      upstream = inputs.mcp-nixos.lib.mkMcpNixos { inherit pkgs; };
    in
    {
      packages.mcp-deepseek-search = pkgs.callPackage ./package.nix {
        python3Packages = upstream.pythonPackages;
      };
    };

  flake.modules = {
    nixos.deepseekSearch =
      { personalLogin, ... }:
      {
        sops.secrets.deepseek-search = {
          owner = personalLogin;
          mode = "0400";
        };
      };

    agent.webSearch =
      { deepseekKeyFile, pkgs, ... }:
      let
        package = config.flake.packages.${pkgs.stdenv.hostPlatform.system}.mcp-deepseek-search;
      in
      {
        mcpServers.mcp-deepseek-search = import ../../../lib/agent/python-stdio.nix pkgs package // {
          env.DEEPSEEK_SEARCH_API_KEY.file = deepseekKeyFile;
        };
      };
  };
}
