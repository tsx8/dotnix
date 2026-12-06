{ config, inputs, ... }:
{
  perSystem =
    { pkgs, ... }:
    let
      upstream = inputs.mcp-nixos.lib.mkMcpNixos { inherit pkgs; };
    in
    {
      packages.mcp-nixos = upstream.overrideAttrs (old: {
        postPatch = (old.postPatch or "") + ''
          substituteInPlace mcp_nixos/sources/flake_inputs.py \
            --replace-fail \
              '["flake", "archive", "--json"]' \
              '["flake", "archive", "--json", "--no-update-lock-file", "--no-write-lock-file"]'
        '';
      });
    };

  flake.modules.agent.nixLookup = { pkgs, ... }: {
    mcpServers.mcp-nixos =
      import ../../lib/agent/python-stdio.nix pkgs
        config.flake.packages.${pkgs.stdenv.hostPlatform.system}.mcp-nixos
      // {
        # The FastMCP banner checks PyPI during startup.
        env.FASTMCP_SHOW_SERVER_BANNER = "false";
      };
  };
}
