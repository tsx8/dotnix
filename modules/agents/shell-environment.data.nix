{
  lib,
  environment,
  wrapperDir,
  homeDirectory,
  stateHome,
  userName,
}:
let
  expand =
    lib.replaceStrings
      [ "$HOME" "\${XDG_STATE_HOME}" "$USER" ]
      [
        homeDirectory
        stateHome
        userName
      ];
in
{
  login = {
    BASH_ENV = "/etc/direnv/bash-env";
    DIRENV_CONFIG = "/etc/direnv";
  };
  path = lib.concatStringsSep ":" (
    lib.unique ([ wrapperDir ] ++ map (profile: "${expand profile}/bin") environment.profiles)
  );
}
