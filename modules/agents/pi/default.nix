{
  config,
  inputs,
  ...
}:
let
  inherit (config) flake;
  userName = config.dotnix.host.userName;
in
{
  dotnix.modules.nixos =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      system = pkgs.stdenv.hostPlatform.system;
      pi = inputs.llm-agents.packages.${system}.pi;
      user = config.users.users.${userName};
      shellEnvironment = import ../../ai/shell-environment/environment.nix {
        inherit lib;
        inherit (config) environment;
        inherit (config.security) wrapperDir;
        homeDirectory = user.home;
        stateHome = "${user.home}/.local/state";
        userName = user.name;
      };
    in
    {
      environment.systemPackages = [
        (pkgs.writeShellScriptBin "pi" ''
          export PATH="${
            pkgs.lib.makeBinPath [
              pkgs.bash
              pkgs.bun
            ]
          }:${shellEnvironment.path}:$PATH"
          ${lib.concatStringsSep "\n" (
            lib.concatLists (
              lib.mapAttrsToList (name: value: [
                "export ${name}=${lib.escapeShellArg value}"
              ]) shellEnvironment.login
            )
          )}
          exec ${pi}/bin/pi "$@"
        '')
      ];
    };

  dotnix.modules.home =
    {
      config,
      lib,
      osConfig,
      pkgs,
      ...
    }:
    let
      mcpPackages = flake.packages.${pkgs.stdenv.hostPlatform.system};

      pythonServer = package: {
        command = "${pkgs.coreutils}/bin/env";
        args = [
          "-u"
          "PYTHONPATH"
          (lib.getExe package)
        ];
      };

      mcpServers = {
        mcp-deepseek-search = pythonServer mcpPackages.mcp-deepseek-search // {
          description = "Web search and webpage fetching through the DeepSeek Search & Fetch APIs.";
          # Resolve at MCP startup so plaintext stays out of the store and mcp.json.
          env.DEEPSEEK_SEARCH_API_KEY = "!${pkgs.coreutils}/bin/cat ${lib.escapeShellArg osConfig.sops.secrets.deepseek-search.path}";
          exposure = "hidden";
          toolExposure = {
            search = "deferred";
            fetch = "deferred";
          };
        };
        mcp-dotnix = pythonServer mcpPackages.mcp-dotnix // {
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
        mcp-nixos = pythonServer mcpPackages.mcp-nixos // {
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
        rea = {
          command = lib.getExe mcpPackages.rea;
          args = [ "mcp" ];
          description = "Reverse engineering: decompile, trace features, and capture runtime evidence from binaries, packages, apps, and protocols.";
          exposure = "hidden";
          timeout = 900;
          toolExposure."*" = "deferred";
        };
      };

      # Compact at about contextWindow/e used tokens; reserve the rest of the model window.
      reserve = window: builtins.ceil (window * 0.63212055882855767);
      # Use the GPT context window, not the smaller pricing tier.
      models = [
        {
          id = "deepseek/deepseek-flash";
          window = 1000000;
        }
        {
          id = "google/gemini-4-hydrogen";
          window = 1048576;
        }
        {
          id = "google/gemini-4-neon";
          window = 1048576;
        }
        {
          id = "openai/gpt-6.2-astra";
          window = 1050000;
          catalogWindow = 272000;
        }
        {
          id = "openai/gpt-6.2-sol";
          window = 1050000;
          catalogWindow = 272000;
        }
        {
          id = "zai-coding-cn/glm-5.3-flash";
          window = 1000000;
        }
        {
          id = "zai-coding-cn/glm-5.4";
          window = 1000000;
        }
      ];
      parts = lib.splitString "/";
      modelsJson = (pkgs.formats.json { }).generate "pi-models.json" {
        providers = builtins.mapAttrs (provider: entries: {
          modelOverrides = builtins.listToAttrs (
            map (m: {
              name = builtins.elemAt (parts m.id) 1;
              value.contextWindow = m.window;
            }) entries
          );
        }) (lib.groupBy (m: builtins.head (parts m.id)) (builtins.filter (m: m ? catalogWindow) models));
      };

      declaredSettings = (pkgs.formats.json { }).generate "pi-declared-settings.json" {
        showCacheMissNotices = true;
        collapseChangelog = true;
        enableInstallTelemetry = false;
        quietStartup = "header";
        defaultProjectTrust = "always";
        defaultProvider = "zai-coding-cn";
        defaultModel = "glm-5.3-flash";
        defaultTools = [
          "+codemode"
          "+grep"
          "+find"
        ];
        enabledModels = map (m: m.id) models;
        compaction.modelOverrides = builtins.listToAttrs (
          map (m: {
            name = m.id;
            value.reserveTokens = reserve m.window;
          }) models
        );
      };
      declaredMcp = (pkgs.formats.json { }).generate "pi-declared-mcp.json" { inherit mcpServers; };

      managedConfigs = [
        {
          name = "settings.json";
          static = declaredSettings;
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
      home.file.".pi/agent/models.json".source = modelsJson;
      home.file.".pi/agent/APPEND_SYSTEM.md".source = ./APPEND_SYSTEM.md;

      home.activation.piSettings = lib.hm.dag.entryAfter [ "linkGeneration" ] (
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
