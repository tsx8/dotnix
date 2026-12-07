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
  ids = lib.mapAttrsToList (_: m: [
    m.provider
    m.id
  ]) config.models;
  selection = config.modelSelection;
in
{
  options = {
    context = mkOption {
      type = types.lines;
      default = "";
      description = "Stable context contributed by selected Agent capabilities.";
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

    providers = mkOption {
      type = types.attrsOf (
        types.submodule {
          options = {
            protocol = mkOption {
              type = types.nullOr types.nonEmptyStr;
              default = null;
            };
            baseUrl = mkOption {
              type = types.nullOr types.nonEmptyStr;
              default = null;
            };
          };
        }
      );
      default = { };
      description = "Provider identities and required access constraints; unspecified access is supplied by the consumer.";
    };

    models = mkOption {
      type = types.attrsOf (
        types.submodule (
          { name, ... }: {
            options = {
              provider = mkOption { type = types.nonEmptyStr; };
              id = mkOption {
                type = types.nonEmptyStr;
                default = name;
              };
              contextWindow = mkOption { type = types.ints.positive; };
            };
          }
        )
      );
      default = { };
      description = "Catalog of model identities and usable context windows, independent of selection.";
    };

    modelSelection = {
      models = mkOption {
        type = types.listOf types.nonEmptyStr;
        default = [ ];
      };
      default = mkOption {
        type = types.nullOr types.nonEmptyStr;
        default = null;
      };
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

  config.assertions =
    lib.mapAttrsToList (name: m: {
      assertion = builtins.hasAttr m.provider config.providers;
      message = "Model ${name} references undeclared provider ${m.provider}.";
    }) config.models
    ++ [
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
      {
        assertion = ids == lib.unique ids;
        message = "Model provider/id pairs must be unique.";
      }
      {
        assertion =
          selection.models == lib.unique selection.models
          && lib.all (n: builtins.hasAttr n config.models) selection.models;
        message = "modelSelection.models must contain distinct catalog keys.";
      }
      {
        assertion = selection.default == null || lib.elem selection.default selection.models;
        message = "modelSelection.default must name a selected model.";
      }
    ];
}
