{ lib, ... }:
{
  options.dotnix.agent.context = lib.mkOption {
    type = lib.types.lines;
    default = "";
    description = "Stable context contributed by selected host features.";
  };
}
