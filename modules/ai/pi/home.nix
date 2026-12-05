{
  config,
  lib,
  pkgs,
  piFiles,
  ...
}:
let
  managedConfigs = [
    {
      name = "settings.json";
      static = piFiles.piDeclaredSettings;
      jqOperation = ''
        ($dynamic * $static)
        | .compaction.modelOverrides |= with_entries(select($static.compaction.modelOverrides[.key] != null))
      '';
    }
    {
      name = "mcp.json";
      static = piFiles.piDeclaredMcp;
      jqOperation = ''
        ($dynamic * $static)
        | .mcpServers |= with_entries(
          if $static.mcpServers[.key].toolExposure? != null
          then .value.toolExposure = $static.mcpServers[.key].toolExposure
          else .
          end
        )
      '';
    }
  ];
in
{
  home = {
    file = {
      ".pi/agent/models.json".source = piFiles.piModels;
      ".pi/agent/APPEND_SYSTEM.md".source = ./APPEND_SYSTEM.md;
    };

    activation.piSettings = lib.hm.dag.entryAfter [ "linkGeneration" ] (
      lib.concatMapStrings (cfg: ''
        ${lib.hm.generators.mkImpureConfigMerger {
          inherit pkgs;
          format = "json";
          empty = "{}";
          inherit (cfg) jqOperation;
          path = "${config.home.homeDirectory}/.pi/agent/${cfg.name}";
          staticSettings = cfg.static;
          mode = "600";
        }}
      '') managedConfigs
    );
  };
}
