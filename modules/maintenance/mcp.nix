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
    piMcpDotnix =
      { pkgs, ... }:
      {
        programs.pi.mcpServers.mcp-dotnix = server pkgs "mcp-dotnix" // {
          description = "Read-only local NixOS diagnostics.";
          exposure = "hidden";
          timeout = 120;
          toolExposure = {
            system_status = "deferred";
            unit_status = "deferred";
            unit_journal = "deferred";
            kernel_log = "deferred";
            boot_list = "deferred";
            disk_status = "deferred";
            network_status = "deferred";
            nixos_generations = "deferred";
          };
        };
      };

    piMcpNixos =
      { pkgs, ... }:
      {
        programs.pi.mcpServers.mcp-nixos = server pkgs "mcp-nixos" // {
          # The FastMCP banner checks PyPI during startup.
          env.FASTMCP_SHOW_SERVER_BANNER = "false";
          description = "Query Nix packages, options, documentation, and flake inputs.";
          exposure = "hidden";
          timeout = 120;
          toolExposure = {
            nix = "deferred";
            nix_versions = "deferred";
          };
        };
      };
  };
}
