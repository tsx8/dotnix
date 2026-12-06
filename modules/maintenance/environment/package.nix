{
  lib,
  stdenvNoCC,
  python3,
  git,
  direnv,
}:

stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "env-inspect";
  version = "0.1.0";
  dontUnpack = true;

  installPhase = ''
    runHook preInstall
    libexec="$out/libexec/env-inspect"
    mkdir -p "$out/bin" "$libexec"
    substitute ${./env_inspect.py} "$out/bin/env-inspect" \
      --replace-fail '@python@' '${lib.getExe python3}' \
      --replace-fail '@version@' '${finalAttrs.version}' \
      --replace-fail '@libexec@' "$libexec"
    chmod +x "$out/bin/env-inspect"
    substitute ${./context.py} "$libexec/context.py" \
      --replace-fail '@git@' '${lib.getExe git}' \
      --replace-fail '@direnv@' '${lib.getExe direnv}'
    cp ${./resources.py} "$libexec/resources.py"
    runHook postInstall
  '';

  meta = {
    description = "Read-only observations of the calling execution context";
    mainProgram = "env-inspect";
    platforms = lib.platforms.linux;
  };
})
