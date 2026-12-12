{
  # Only connections named here are rendered for Pi; an empty toolExposure keeps all tools hidden.
  mcp-deepseek-search = {
    description = "Web search and webpage fetching through the DeepSeek Search & Fetch APIs.";
    toolExposure = {
      search = "deferred";
      fetch = "deferred";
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
