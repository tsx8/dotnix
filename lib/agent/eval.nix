{
  pkgs,
  modules,
  specialArgs ? { },
}:
let
  evaluated = pkgs.lib.evalModules {
    class = "agent";
    inherit specialArgs;
    modules = [
      ./options.nix
      { _module.args.pkgs = pkgs; }
    ]
    ++ modules;
  };
  capabilities = removeAttrs evaluated.config [ "assertions" ];
  facts = {
    inherit (capabilities)
      mcpServers
      models
      providers
      modelSelection
      ;
    skillPaths = builtins.mapAttrs (_: skill: toString skill.source) capabilities.skills;
  };
  failed = builtins.filter (item: !item.assertion) evaluated.config.assertions;
in
if failed == [ ] then
  builtins.deepSeq facts capabilities
else
  throw (
    "Failed Agent assertions:\n" + pkgs.lib.concatMapStringsSep "\n" (item: "- ${item.message}") failed
  )
