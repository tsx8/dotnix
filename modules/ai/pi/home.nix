{
  agent,
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.programs.pi-coding-agent;
  json = pkgs.formats.json { };
  nativeId = m: "${m.provider}/${m.id}";
  # Compare against the bundled Pi catalog, not the desired window; recheck these values on a Pi update.
  catalogWindows = {
    deepseek.deepseek-flash = 1000000;
    google.gemini-4-hydrogen = 1048576;
    google.gemini-4-neon = 1048576;
    openai."gpt-6.2-astra" = 272000;
    openai."gpt-6.2-sol" = 272000;
    zai-coding-cn."glm-5.3-flash" = 1000000;
    zai-coding-cn."glm-5.4" = 1000000;
  };
  select =
    key:
    let
      m = agent.models.${key};
      access = agent.providers.${m.provider};
    in
    if
      !(builtins.hasAttr m.provider catalogWindows) || access.protocol != null || access.baseUrl != null
    then
      throw "Pi has no binding for the requested access to provider '${m.provider}'."
    else if !(builtins.hasAttr m.id catalogWindows.${m.provider}) then
      throw "Pi has no exact catalog binding for '${nativeId m}'; enabledModels also accepts fuzzy matches and patterns."
    else
      m;
  selected = map select agent.modelSelection.models;
  default = select agent.modelSelection.default;
  overrides = lib.groupBy (m: m.provider) (
    builtins.filter (m: catalogWindows.${m.provider}.${m.id} != m.contextWindow) selected
  );
  # Compact at about contextWindow/e used tokens; reserve the rest of the model window.
  reserve = window: builtins.ceil (window * 0.63212055882855767);
  piBash = pkgs.writeShellScript "pi-bash" ''
    export DIRENV_CONFIG=/etc/direnv
    export BASH_ENV="$DIRENV_CONFIG/bash-env"
    exec ${lib.getExe pkgs.bashInteractive} "$@"
  '';
  settings = {
    shellPath = toString piBash;
    showCacheMissNotices = true;
    collapseChangelog = true;
    enableInstallTelemetry = false;
    quietStartup = "header";
    defaultProjectTrust = "always";
    defaultTools = [
      "+codemode"
      "+grep"
      "+find"
    ];
    compaction.modelOverrides = builtins.listToAttrs (
      map (
        m:
        lib.nameValuePair (nativeId m) {
          reserveTokens = reserve m.contextWindow;
        }
      ) selected
    );
  }
  // lib.optionalAttrs (selected != [ ]) {
    enabledModels = map nativeId selected;
  }
  // lib.optionalAttrs (agent.modelSelection.default != null) {
    defaultProvider = default.provider;
    defaultModel = default.id;
  };

  policies = import ./mcp-policy.data.nix;
  namespaces = map (lib.replaceStrings [ "-" ] [ "_" ]) (builtins.attrNames agent.mcpServers);
  # Pi expands $NAME and executes a leading !; $$ and $! encode literal characters.
  encodeEnv =
    _: value:
    if builtins.isString value then
      lib.replaceStrings [ "$" "!" ] [ "$$" "$!" ] value
    else
      "!${pkgs.coreutils}/bin/cat ${lib.escapeShellArg value.file}";
  servers = lib.mapAttrs (
    name: server:
    if builtins.match "[a-zA-Z0-9_-]+" name == null then
      throw "Invalid Pi MCP server name '${name}'."
    else if lib.any (s: s == "~" || lib.hasPrefix "~/" s) ([ server.command ] ++ server.args) then
      throw "Pi would expand a literal home-relative command or argument on MCP server '${name}'."
    else
      {
        inherit (server) command args;
        exposure = "hidden";
      }
      // lib.optionalAttrs (server.env != { }) { env = lib.mapAttrs encodeEnv server.env; }
      // (policies.${name}
        or (throw "Pi needs an explicit tool exposure policy for MCP server '${name}'.")
      )
  ) agent.mcpServers;
  managedConfigs = [
    {
      name = "settings.json";
      static = json.generate "pi-declared-settings.json" settings;
      jqOperation = ''
        ($dynamic * $static)
        | .compaction.modelOverrides |= with_entries(select($static.compaction.modelOverrides[.key] != null))
      ''
      + lib.optionalString (
        agent.modelSelection.default == null
      ) "| del(.defaultProvider, .defaultModel)\n"
      + lib.optionalString (selected == [ ]) "| del(.enabledModels)\n";
    }
    {
      name = "mcp.json";
      static = json.generate "pi-declared-mcp.json" { mcpServers = servers; };
      jqOperation = ''
        ($dynamic * $static)
        | .mcpServers |= with_entries(
          $static.mcpServers[.key] as $server
          | if $server == null then .
            elif (.value | has("url") or has("headers") or has("auth") or has("oauth") or (has("type") and .type != "stdio"))
            then error("Pi MCP server '\(.key)' has transport settings incompatible with declared stdio")
            else .value.toolExposure = $server.toolExposure
            end
        )
      '';
    }
  ];
in
{
  assertions = [
    {
      assertion = namespaces == lib.unique namespaces;
      message = "Pi MCP server names must remain distinct when '-' is normalized to '_'.";
    }
    {
      assertion = cfg.settings == { };
      message = "dotnix manages Pi settings.json with its field merger; programs.pi-coding-agent.settings would add a second writer.";
    }
  ];

  programs.pi-coding-agent = {
    enable = true;
    package = null;
    appendSystem = ./APPEND_SYSTEM.md;
    models.providers = lib.mapAttrs (_: entries: {
      modelOverrides = builtins.listToAttrs (
        map (m: lib.nameValuePair m.id { inherit (m) contextWindow; }) entries
      );
    }) overrides;
  };

  home.activation.piSettings = lib.hm.dag.entryAfter [ "linkGeneration" ] (
    lib.concatMapStrings (entry: ''
      ${lib.hm.generators.mkImpureConfigMerger {
        inherit pkgs;
        format = "json";
        empty = "{}";
        inherit (entry) jqOperation;
        path = "${cfg.configDir}/${entry.name}";
        staticSettings = entry.static;
        mode = "600";
      }}
    '') managedConfigs
  );
}
