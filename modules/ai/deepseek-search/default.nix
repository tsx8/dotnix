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

    homeManager.piMcpDeepseekSearch =
      {
        lib,
        osConfig,
        pkgs,
        ...
      }:
      let
        package = config.flake.packages.${pkgs.stdenv.hostPlatform.system}.mcp-deepseek-search;
      in
      {
        dotnix.pi.mcpServers.mcp-deepseek-search = import ../pi/python-server.nix pkgs package // {
          description = "Web search and webpage fetching through the DeepSeek Search & Fetch APIs.";
          # Resolve at MCP startup so plaintext stays out of the store and mcp.json.
          env.DEEPSEEK_SEARCH_API_KEY = "!${pkgs.coreutils}/bin/cat ${lib.escapeShellArg osConfig.sops.secrets.deepseek-search.path}";
          exposure = "hidden";
          toolExposure = {
            search = "deferred";
            fetch = "deferred";
          };
        };
      };
  };
}
