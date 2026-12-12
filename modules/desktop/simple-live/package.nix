{
  lib,
  flutter347,
  autoPatchelfHook,
  mpv-unwrapped,
  alsa-lib,
  makeDesktopItem,
  copyDesktopItems,
  jq,
  appSrc,
}:
let
  appDir = "simple_live_app";
  pubspec = builtins.readFile (appSrc + "/${appDir}/pubspec.yaml");
  versionLines = builtins.filter (line: builtins.match "version[[:blank:]]*:.*" line != null) (
    lib.splitString "\n" pubspec
  );
  versionParts =
    if builtins.length versionLines == 1 then
      builtins.match "version:[[:blank:]]+([0-9]+\\.[0-9]+\\.[0-9]+)\\+([0-9]+)" (
        builtins.head versionLines
      )
    else
      null;
  version =
    if versionParts == null then
      throw "simple-live-app: expected one top-level 'version: X.Y.Z+BUILD' line in ${appDir}/pubspec.yaml"
    else
      builtins.elemAt versionParts 0;
  buildNumber = builtins.elemAt versionParts 1;
in
flutter347.buildFlutterApplication {
  pname = "simple-live-app";
  inherit version;

  src = appSrc;
  sourceRoot = "source/${appDir}";
  pubspecLock = lib.importJSON ./pubspec.lock.json;
  gitHashes = {
    dart_quickjs = "sha256-pG/ilzlQdWhR4oWBKFkjsRWLOgajhiZFdseT99uDhW8=";
    native_toolchain_c = "sha256-pG/ilzlQdWhR4oWBKFkjsRWLOgajhiZFdseT99uDhW8=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    copyDesktopItems
  ];
  buildInputs = [
    mpv-unwrapped
    alsa-lib
  ];

  desktopItems = [
    (makeDesktopItem {
      name = "simple-live-app";
      exec = "simple_live_app";
      icon = "simple-live-app";
      desktopName = "Simple Live";
      categories = [
        "AudioVideo"
        "Video"
      ];
    })
  ];

  postInstall = ''
    if ! ${lib.getExe jq} -e --arg version '${version}' --arg build '${buildNumber}' \
      '.version == $version and .build_number == $build' \
      "$out/app/simple-live-app/data/flutter_assets/version.json" >/dev/null; then
      echo 'simple-live-app: Flutter bundle version does not match pubspec.yaml (${version}+${buildNumber})' >&2
      exit 1
    fi
    install -Dm644 assets/logo.png "$out/share/icons/simple-live-app.png"
  '';
  extraWrapProgramArgs = [
    "--prefix"
    "LD_LIBRARY_PATH"
    ":"
    "${placeholder "out"}/app/simple-live-app/lib"
  ];

  meta = {
    description = "Multi-platform live streaming client";
    homepage = "https://github.com/xiaoyaocz/dart_simple_live";
    license = lib.licenses.gpl3Plus;
    platforms = lib.platforms.linux;
    mainProgram = "simple_live_app";
  };
}
