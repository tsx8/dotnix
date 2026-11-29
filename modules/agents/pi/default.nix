{
  config,
  inputs,
  ...
}:
{
  dotnix.modules.nixos =
    { pkgs, ... }:
    let
      system = pkgs.stdenv.hostPlatform.system;
      pi = inputs.llm-agents.packages.${system}.pi;
    in
    {
      environment.systemPackages = [
        (pkgs.writeShellScriptBin "pi" ''
          export PATH="${
            pkgs.lib.makeBinPath [
              pkgs.bash
              pkgs.bun
            ]
          }:$PATH"
          export BASH_ENV=/etc/direnv/bash-env
          exec ${pi}/bin/pi "$@"
        '')
        config.flake.packages.${system}.mcp-dotnix
        config.flake.packages.${system}.mcp-nixos
      ];
    };

  dotnix.modules.home =
    {
      lib,
      osConfig,
      pkgs,
      ...
    }:
    let
      mcpPackages = config.flake.packages.${pkgs.stdenv.hostPlatform.system};

      mcpServers = {
        mcp-deepseek-search = {
          command = "${pkgs.coreutils}/bin/env";
          args = [
            "-u"
            "PYTHONPATH"
            (lib.getExe mcpPackages.mcp-deepseek-search)
          ];
          description = "Web search and webpage fetching through the DeepSeek Search & Fetch APIs.";
          # Resolve at MCP startup so plaintext stays out of the store and mcp.json.
          env.DEEPSEEK_SEARCH_API_KEY = "!${pkgs.coreutils}/bin/cat ${lib.escapeShellArg osConfig.sops.secrets.deepseek-search.path}";
          exposure = "hidden";
          toolExposure = {
            search = "deferred";
            fetch = "deferred";
          };
        };
        mcp-dotnix = {
          command = "${pkgs.coreutils}/bin/env";
          args = [
            "-u"
            "PYTHONPATH"
            (lib.getExe mcpPackages.mcp-dotnix)
          ];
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
        mcp-nixos = {
          command = "${pkgs.coreutils}/bin/env";
          args = [
            "-u"
            "PYTHONPATH"
            (lib.getExe mcpPackages.mcp-nixos)
          ];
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

      mergeObject = pkgs.writeText "pi-merge-object.jq" "$dynamic * $static";
      mergeSettings = pkgs.writeText "pi-merge-settings.jq" ''
        ($dynamic * $static)
        | .compaction.modelOverrides |= with_entries(select($static.compaction.modelOverrides[.key] != null))
      '';
      managedConfigs = [
        {
          name = "settings.json";
          static = declaredSettings;
          filter = mergeSettings;
        }
        {
          name = "mcp.json";
          static = declaredMcp;
          filter = mergeObject;
        }
      ];
    in
    {
      home.file.".pi/agent/models.json".source = modelsJson;
      home.file.".pi/agent/APPEND_SYSTEM.md".source = ./APPEND_SYSTEM.md;

      home.activation.piSettings = lib.hm.dag.entryAfter [ "linkGeneration" ] (
        ''
          merge_pi_config() (
            set -euo pipefail
            config_path="$1"
            static_path="$2"
            filter_path="$3"
            create="$4"
            snapshot_path=
            candidate_path=
            trap '[[ -z "$snapshot_path" ]] || rm -f -- "$snapshot_path"; [[ -z "$candidate_path" ]] || rm -f -- "$candidate_path"' EXIT

            if [[ -v DRY_RUN ]]; then
              echo "Would merge declared Pi config into $config_path"
              exit 0
            fi
            if [[ ! -e "$config_path" && ! -L "$config_path" ]] && (( ! create )); then
              exit 0
            fi
            if [[ -L "$config_path" || ( -e "$config_path" && ( ! -f "$config_path" || ! -w "$config_path" ) ) ]]; then
              echo "Pi config at '$config_path' must be a regular writable file" >&2
              exit 1
            fi

            ${pkgs.coreutils}/bin/mkdir -p "$(${pkgs.coreutils}/bin/dirname "$config_path")" || exit 1
            dynamic='{}'
            if [[ -e "$config_path" ]]; then
              snapshot_path="$(${pkgs.coreutils}/bin/mktemp "$config_path.snapshot.XXXXXX")" || exit 1
              ${pkgs.coreutils}/bin/cp -p -- "$config_path" "$snapshot_path" || exit 1
              if ! dynamic="$(${pkgs.jq}/bin/jq -e 'select(type == "object")' "$snapshot_path" 2>/dev/null)"; then
                echo "Pi config at '$config_path' is not a JSON object; leaving the file unchanged" >&2
                exit 1
              fi
            fi

            if ! merged="$(${pkgs.jq}/bin/jq -n -f "$filter_path" \
              --argjson dynamic "$dynamic" \
              --argjson static "$(${pkgs.coreutils}/bin/cat "$static_path")")"; then
              echo "Merging Pi config for '$config_path' failed" >&2
              exit 1
            fi

            candidate_path="$(${pkgs.coreutils}/bin/mktemp "$config_path.candidate.XXXXXX")" || exit 1
            printf '%s\n' "$merged" > "$candidate_path" || exit 1
            if [[ -n "$snapshot_path" ]]; then
              ${pkgs.coreutils}/bin/chmod --reference="$snapshot_path" -- "$candidate_path" || exit 1
              if [[ -L "$config_path" ]] || ! ${pkgs.diffutils}/bin/cmp -s -- "$snapshot_path" "$config_path"; then
                echo "Pi config at '$config_path' changed during activation; keeping the newer file" >&2
                exit 1
              fi
            elif [[ -e "$config_path" || -L "$config_path" ]]; then
              echo "Pi config at '$config_path' was created during activation; keeping the newer file" >&2
              exit 1
            fi
            ${pkgs.coreutils}/bin/mv -f -- "$candidate_path" "$config_path" || exit 1
            candidate_path=
          )
        ''
        + lib.concatMapStrings (cfg: ''
          merge_pi_config "$HOME/.pi/agent/${cfg.name}" '${cfg.static}' '${cfg.filter}' ${
            if cfg.create or true then "1" else "0"
          } || exit 1
        '') managedConfigs
      );
    };
}
