{
  agent,
  config,
  lib,
  pkgs,
  piFiles,
  ...
}:
let
  json = pkgs.formats.json { };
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
      static = piFiles.piDeclaredSettings;
      jqOperation = ''
        ($dynamic * $static)
        | .compaction.modelOverrides |= with_entries(select($static.compaction.modelOverrides[.key] != null))
      '';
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
  ];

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
