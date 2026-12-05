{ config, ... }:
let
  server =
    pkgs: name:
    import ./python-server.nix pkgs config.flake.packages.${pkgs.stdenv.hostPlatform.system}.${name};
in
{
  flake.modules.homeManager = {
    piMcpDotnix =
      { pkgs, ... }:
      {
        dotnix.pi.mcpServers.mcp-dotnix = server pkgs "mcp-dotnix" // {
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
        dotnix.pi.mcpServers.mcp-nixos = server pkgs "mcp-nixos" // {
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
