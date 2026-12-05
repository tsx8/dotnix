{ config, lib, ... }:
let
  inherit (lib) mkOption types;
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
  ];
}
