{
  config,
  lib,
  pkgs,
  piModels,
  piDeclaredSettings,
  ...
}:
let
  json = pkgs.formats.json { };
  declaredMcp = json.generate "pi-declared-mcp.json" { inherit (config.dotnix.pi) mcpServers; };
  managedConfigs = [
    {
      name = "settings.json";
      static = piDeclaredSettings;
      jqOperation = ''
        ($dynamic * $static)
        | .compaction.modelOverrides |= with_entries(select($static.compaction.modelOverrides[.key] != null))
      '';
    }
    {
      name = "mcp.json";
      static = declaredMcp;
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
  options.dotnix.pi.mcpServers = lib.mkOption {
    type = lib.types.attrsOf (lib.types.attrsOf json.type);
    default = { };
    description = "MCP servers declared for Pi's mutable mcp.json.";
  };

  config.home = {
    file = {
      ".pi/agent/models.json".source = piModels;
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
