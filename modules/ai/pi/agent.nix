{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.programs.pi;
  modelId = lib.types.strMatching "[^/[:space:]]+/[^/[:space:]]+";
  modelIds = map (m: m.id) cfg.models;
  parts = lib.splitString "/";
  providerOf = id: builtins.head (parts id);
  modelOf = id: builtins.elemAt (parts id) 1;
  overrides = lib.groupBy (m: providerOf m.id) (
    builtins.filter (m: m.overrideContextWindow) cfg.models
  );
  # Compact at about contextWindow/e used tokens; reserve the rest of the model window.
  reserve = window: builtins.ceil (window * 0.63212055882855767);
  json = pkgs.formats.json { };
in
{
  options.programs.pi = {
    models = lib.mkOption {
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            id = lib.mkOption { type = modelId; };
            contextWindow = lib.mkOption { type = lib.types.ints.positive; };
            overrideContextWindow = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = "Write this context window to Pi's models.json as a provider model override.";
            };
          };
        }
      );
      description = "Ordered Pi model IDs and their usable context windows.";
    };

    mcpServers = lib.mkOption {
      type = lib.types.attrsOf (lib.types.attrsOf json.type);
      default = { };
      description = "Native MCP server declarations for Pi.";
    };

    defaultModel = lib.mkOption {
      type = modelId;
      default = "zai-coding-cn/glm-5.3-flash";
      description = "Default provider/model ID from the enabled models.";
    };
  };

  config = {
    programs.pi.models = [
      {
        id = "deepseek/deepseek-flash";
        contextWindow = 1000000;
      }
      {
        id = "google/gemini-4-hydrogen";
        contextWindow = 1048576;
      }
      {
        id = "google/gemini-4-neon";
        contextWindow = 1048576;
      }
      # Use the GPT context window, not the smaller pricing tier.
      {
        id = "openai/gpt-6.2-astra";
        contextWindow = 1050000;
        overrideContextWindow = true;
      }
      {
        id = "openai/gpt-6.2-sol";
        contextWindow = 1050000;
        overrideContextWindow = true;
      }
      {
        id = "zai-coding-cn/glm-5.3-flash";
        contextWindow = 1000000;
      }
      {
        id = "zai-coding-cn/glm-5.4";
        contextWindow = 1000000;
      }
    ];

    assertions = [
      {
        assertion = builtins.length modelIds == builtins.length (lib.unique modelIds);
        message = "programs.pi.models must have unique provider/model IDs.";
      }
      {
        assertion = builtins.elem cfg.defaultModel modelIds;
        message = "programs.pi.defaultModel must be one of programs.pi.models.";
      }
    ];

    agent.build.piModels = json.generate "pi-models.json" {
      providers = builtins.mapAttrs (_: entries: {
        modelOverrides = builtins.listToAttrs (
          map (m: {
            name = modelOf m.id;
            value.contextWindow = m.contextWindow;
          }) entries
        );
      }) overrides;
    };

    agent.build.piDeclaredMcp = json.generate "pi-declared-mcp.json" { inherit (cfg) mcpServers; };

    agent.build.piDeclaredSettings = json.generate "pi-declared-settings.json" {
      showCacheMissNotices = true;
      collapseChangelog = true;
      enableInstallTelemetry = false;
      quietStartup = "header";
      defaultProjectTrust = "always";
      defaultProvider = providerOf cfg.defaultModel;
      defaultModel = modelOf cfg.defaultModel;
      defaultTools = [
        "+codemode"
        "+grep"
        "+find"
      ];
      enabledModels = modelIds;
      compaction.modelOverrides = builtins.listToAttrs (
        map (m: {
          name = m.id;
          value.reserveTokens = reserve m.contextWindow;
        }) cfg.models
      );
    };
  };
}
