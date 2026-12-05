{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  runtimeFile = types.addCheck types.externalPath (
    s:
    let
      path = toString (/. + s);
    in
    !(builtins.hasContext s)
    && path != "/"
    && path != builtins.storeDir
    && !(lib.hasPrefix "${builtins.storeDir}/" path)
  );
  fileReference = types.submodule { options.file = mkOption { type = runtimeFile; }; };
  envValue = types.either types.str (
    types.addCheck fileReference (v: builtins.isAttrs v && v ? file)
  );
  named = pattern: attrs: lib.all (n: builtins.match pattern n != null) (builtins.attrNames attrs);
in
{
  options = {
    agent.build = lib.mkOption {
      type = lib.types.attrsOf lib.types.package;
      default = { };
      description = "Build products of the selected Agent modules.";
    };

    skills = mkOption {
      type = types.attrsOf (
        types.submodule {
          options.source = mkOption { type = types.path; };
        }
      );
      default = { };
      description = "Skill directories containing SKILL.md, keyed by their install name.";
    };

    mcpServers = mkOption {
      type = types.attrsOf (
        types.uniq (
          types.submodule {
            options = {
              command = mkOption { type = types.nonEmptyStr; };
              args = mkOption {
                type = types.listOf types.str;
                default = [ ];
              };
              env = mkOption {
                type = types.addCheck (types.attrsOf envValue) (named "[A-Za-z_][A-Za-z0-9_]*");
                default = { };
              };
            };
          }
        )
      );
      default = { };
      description = "Selected stdio connections; env values are non-secret literals or runtime file references.";
    };

    assertions = mkOption {
      type = types.listOf (
        types.submodule {
          options = {
            assertion = mkOption { type = types.bool; };
            message = mkOption { type = types.str; };
          };
        }
      );
      default = [ ];
      description = "Conditions that must hold before returning the Agent configuration.";
    };
  };

  config.assertions = [
    {
      assertion =
        named "[a-z0-9]+(-[a-z0-9]+)*" config.skills
        && lib.all (n: builtins.stringLength n <= 64) (builtins.attrNames config.skills);
      message = "Skill names must be lowercase alphanumeric words separated by hyphens (1–64 characters).";
    }
    {
      assertion = named "[a-zA-Z0-9][a-zA-Z0-9._-]*" config.mcpServers;
      message = "MCP connection names must be identifiers, not paths.";
    }
  ];
}
