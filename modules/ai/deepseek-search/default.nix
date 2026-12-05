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

    agent.piMcpDeepseekSearch =
      {
        deepseekKeyFile,
        lib,
        pkgs,
        ...
      }:
      let
        package = config.flake.packages.${pkgs.stdenv.hostPlatform.system}.mcp-deepseek-search;
      in
      {
        assertions = [
          {
            assertion =
              builtins.isString deepseekKeyFile
              && !(builtins.hasContext deepseekKeyFile)
              && lib.hasPrefix "/" deepseekKeyFile
              && !(lib.hasPrefix "${builtins.storeDir}/" deepseekKeyFile);
            message = "deepseekKeyFile must be an absolute runtime path string outside the Nix store.";
          }
        ];
        programs.pi.mcpServers.mcp-deepseek-search =
          import ../../../lib/agent/python-stdio.nix pkgs package
          // {
            description = "Web search and webpage fetching through the DeepSeek Search & Fetch APIs.";
            # Resolve at MCP startup so plaintext stays out of the store and mcp.json.
            env.DEEPSEEK_SEARCH_API_KEY = "!${pkgs.coreutils}/bin/cat ${lib.escapeShellArg deepseekKeyFile}";
            exposure = "hidden";
            toolExposure = {
              search = "deferred";
              fetch = "deferred";
            };
          };
      };
  };
}
