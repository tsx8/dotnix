{
  mcp-deepseek-search = {
    description = "Web search and webpage fetching through the DeepSeek Search & Fetch APIs.";
    toolExposure = {
      search = "deferred";
      fetch = "deferred";
    };
  };
  mcp-dotnix = {
    description = "Read-only local NixOS diagnostics.";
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
  mcp-nixos = {
    description = "Query Nix packages, options, documentation, and flake inputs.";
    timeout = 120;
    toolExposure = {
      nix = "deferred";
      nix_versions = "deferred";
    };
  };
  rea = {
    description = "Reverse engineering: decompile, trace features, and capture runtime evidence from binaries, packages, apps, and protocols.";
    timeout = 900;
    toolExposure."*" = "deferred";
  };
}
