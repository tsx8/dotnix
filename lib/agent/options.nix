{ lib, ... }:
{
  options = {
    agent.build = lib.mkOption {
      type = lib.types.attrsOf lib.types.package;
      default = { };
      description = "Build products of the selected Agent modules.";
    };

    assertions = lib.mkOption {
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            assertion = lib.mkOption { type = lib.types.bool; };
            message = lib.mkOption { type = lib.types.str; };
          };
        }
      );
      default = [ ];
      description = "Conditions that must hold before the Agent evaluation is returned.";
    };
  };
}
