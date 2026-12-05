{ config, inputs, ... }:
let
  server =
    pkgs: name:
    import ../../lib/agent/python-stdio.nix pkgs
      config.flake.packages.${pkgs.stdenv.hostPlatform.system}.${name};
in
{
  perSystem =
    { pkgs, ... }:
    let
      upstream = inputs.mcp-nixos.lib.mkMcpNixos { inherit pkgs; };
    in
    {
      packages = {
        mcp-dotnix = pkgs.callPackage ./mcp-dotnix/package.nix {
          python3Packages = upstream.pythonPackages;
        };

        mcp-nixos = upstream.overrideAttrs (old: {
          postPatch = (old.postPatch or "") + ''
            substituteInPlace mcp_nixos/sources/flake_inputs.py \
              --replace-fail \
                '["flake", "archive", "--json"]' \
                '["flake", "archive", "--json", "--no-update-lock-file", "--no-write-lock-file"]'
          '';
        });
      };
    };

  flake.modules.agent = {
    localDiagnostics = { pkgs, ... }: { mcpServers.mcp-dotnix = server pkgs "mcp-dotnix"; };

    nixLookup = { pkgs, ... }: {
      mcpServers.mcp-nixos = server pkgs "mcp-nixos" // {
        # The FastMCP banner checks PyPI during startup.
        env.FASTMCP_SHOW_SERVER_BANNER = "false";
      };
    };
  };
}
