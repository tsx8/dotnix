let
  direnvEtc = "direnv";
  bashEnvEtc = "${direnvEtc}/bash-env";
in
{
  inherit bashEnvEtc;
  direnvVariables = {
    BASH_ENV = "/etc/${bashEnvEtc}";
    DIRENV_CONFIG = "/etc/${direnvEtc}";
  };

  profilePath =
    {
      lib,
      osConfig,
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
    lib.concatStringsSep ":" (
      lib.unique (
        [ osConfig.security.wrapperDir ]
        ++ map (profile: "${expand profile}/bin") osConfig.environment.profiles
      )
    );
}
