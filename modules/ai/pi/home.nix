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
  catalogWindows = lib.importJSON ./model-catalog.json;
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
  inherit (import ../../project-environment/environment.nix) direnvVariables;
  piBash = pkgs.writeShellScript "pi-bash" ''
    ${lib.toShellVars direnvVariables}
    if [[ ! -r $BASH_ENV || ! -r $DIRENV_CONFIG/direnvrc ]]; then
      printf 'Pi Bash requires %s and %s/direnvrc (dotnix projectEnvironment).\n' "$BASH_ENV" "$DIRENV_CONFIG" >&2
      exit 1
    fi
    export BASH_ENV DIRENV_CONFIG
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
  }
  // lib.optionalAttrs (selected != [ ]) {
    enabledModels = map nativeId selected;
  }
  // lib.optionalAttrs (agent.modelSelection.default != null) {
    defaultProvider = default.provider;
    defaultModel = default.id;
  };

  policies = import ./mcp-policy.data.nix;
  namespaces = map (lib.replaceStrings [ "-" ] [ "_" ]) (builtins.attrNames policies);
  # Pi expands $NAME and executes a leading !; $$ and $! encode literal characters.
  encodeLiteral =
    _: value:
    if builtins.isString value then lib.replaceStrings [ "$" "!" ] [ "$$" "$!" ] value else value;
  servers = lib.mapAttrs (
    name: policy:
    let
      server =
        agent.mcpServers.${name} or (throw "Pi MCP policy selects undeclared connection '${name}'.");
      unsupported = lib.subtractLists [ "description" "timeout" "toolExposure" ] (
        builtins.attrNames policy
      );
      validExposures = lib.all (
        mode:
        lib.elem mode [
          "hidden"
          "codemode"
          "deferred"
          "direct"
        ]
      ) (builtins.attrValues policy.toolExposure);
    in
    if builtins.match "[a-zA-Z0-9_-]+" name == null then
      throw "Invalid Pi MCP server name '${name}'."
    else if unsupported != [ ] then
      throw "Unsupported Pi MCP policy fields for '${name}': ${lib.concatStringsSep ", " unsupported}."
    else if !(policy ? toolExposure) || !builtins.isAttrs policy.toolExposure then
      throw "Pi needs an explicit toolExposure mapping for MCP server '${name}'."
    else if !validExposures then
      throw "Invalid Pi MCP tool exposure for server '${name}'."
    else if lib.any (s: s == "~" || lib.hasPrefix "~/" s) ([ server.command ] ++ server.args) then
      throw "Pi would expand a literal home-relative command or argument on MCP server '${name}'."
    else
      {
        inherit (server) command args;
        exposure = "hidden";
      }
      // lib.optionalAttrs (server.env != { }) {
        env = lib.hm.mcp.renderEnv (path: "!${pkgs.coreutils}/bin/cat ${lib.escapeShellArg path}") (
          lib.mapAttrs encodeLiteral server.env
        );
      }
      // policy
  ) policies;
  mcpDeclarations = json.generate "pi-declared-mcp.json" {
    revisions = lib.mapAttrs (_: server: builtins.hashString "sha256" (builtins.toJSON server)) servers;
    mcpServers = servers;
  };
  readMcpConfig = pkgs.writeShellScript "pi-read-mcp-config" ''
    previous="''${1:+$1/pi-declared-mcp.json}"
    if [[ ! -r "$previous" ]]; then
      previous=/dev/null
    fi
    exec ${lib.getExe pkgs.jaq} -c --slurpfile previous "$previous" '{config: ., previous: $previous[0]}' "$2"
  '';
  managedConfigs = [
    {
      name = "settings.json";
      static = json.generate "pi-declared-settings.json" settings;
      jqOperation =
        "($dynamic * $static)\n"
        + lib.optionalString (
          agent.modelSelection.default == null
        ) "| del(.defaultProvider, .defaultModel)\n"
        + lib.optionalString (selected == [ ]) "| del(.enabledModels)\n";
    }
    {
      name = "mcp.json";
      static = mcpDeclarations;
      empty = ''{"config":{}}'';
      reader = "${readMcpConfig} \"\${oldGenPath:-}\"";
      jqOperation = builtins.readFile ./merge-mcp.jq;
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
    appendSystem = lib.mkBefore (
      lib.concatStringsSep "\n\n" [
        (builtins.readFile ./APPEND_SYSTEM.md)
        agent.context
        ''
          The default local Bash tool starts a new process each time and loads authorized direnv state for its starting directory. A command's cd and export do not persist into later calls.
        ''
      ]
    );
    models.providers = lib.mapAttrs (_: entries: {
      modelOverrides = builtins.listToAttrs (
        map (m: lib.nameValuePair m.id { inherit (m) contextWindow; }) entries
      );
    }) overrides;
  };

  home.file."${cfg.configDir}/extensions/session.ts".source = ./session.ts;

  home.extraBuilderCommands = ''
    ln -s ${mcpDeclarations} "$out/pi-declared-mcp.json"
  '';

  home.activation.piSettings = lib.hm.dag.entryAfter [ "linkGeneration" ] (
    lib.concatMapStrings (entry: ''
      ${lib.hm.generators.mkImpureConfigMerger {
        inherit pkgs;
        format = "json";
        empty = entry.empty or "{}";
        inherit (entry) jqOperation;
        path = "${cfg.configDir}/${entry.name}";
        staticSettings = entry.static;
        mode = "600";
        reader = entry.reader or null;
      }}
    '') managedConfigs
  );
}
