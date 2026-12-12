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
  capabilities = {
    inherit (evaluated.config)
      context
      skills
      providers
      models
      modelSelection
      mcpServers
      ;
  };
  facts = capabilities // {
    skills = builtins.mapAttrs (_: skill: toString skill.source) capabilities.skills;
  };
  failed = builtins.filter (item: !item.assertion) evaluated.config.assertions;
in
if failed == [ ] then
  builtins.deepSeq facts capabilities
else
  throw (
    "Failed Agent assertions:\n" + pkgs.lib.concatMapStringsSep "\n" (item: "- ${item.message}") failed
  )
