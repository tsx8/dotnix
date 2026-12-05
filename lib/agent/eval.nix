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
  failed = builtins.filter (item: !item.assertion) evaluated.config.assertions;
in
if failed == [ ] then
  { inherit (evaluated) config; }
else
  throw (
    "Failed Agent assertions:\n" + pkgs.lib.concatMapStringsSep "\n" (item: "- ${item.message}") failed
  )
