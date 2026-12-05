{
  lib,
  stdenvNoCC,
  fetchurl,
  makeBinaryWrapper,
  nodejs_24,
  ghidra,
  rizin,
  binutils,
  gdb,
  apktool,
  android-tools,
  wireshark-cli,
  mitmproxy,
  sigrok-cli,
  jdk25,
  unzip,
  file,
}:

let
  # REA discovers Java decompilation only through this pinned headless server; the
  # version and digest are the ones its own doctor command accepts.
  jadxHeadlessMcp = fetchurl {
    url = "https://github.com/1013503897/jadx-headless-mcp/releases/download/v0.7.1/jadx-headless-mcp-0.7.1-all.jar";
    hash = "sha256-bl6s9QC2QpK/tzxJeXwZWPbuRGRuQ+hoA5rn/rVz/3U=";
  };
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "rea-agents";
  version = "6.10.1";

  src = fetchurl {
    url = "https://registry.npmjs.org/rea-agents/-/rea-agents-${finalAttrs.version}.tgz";
    hash = "sha256-6M8IyfqVTpmPyIaMI/qOX1GM25VTSI7CJ7MaO7aQMVA=";
  };

  sourceRoot = "package";

  nativeBuildInputs = [ makeBinaryWrapper ];

  dontBuild = true;

  installPhase = ''
    runHook preInstall

    install -d "$out/lib/rea" "$out/bin" "$out/share/jadx-headless-mcp"
    cp -R . "$out/lib/rea/"
    install -Dm644 ${jadxHeadlessMcp} "$out/share/jadx-headless-mcp/jadx-headless-mcp.jar"

    ghidra_home="$(dirname "$(dirname "$(find ${ghidra} -maxdepth 4 -type f -name analyzeHeadless | head -n 1)")")"
    if [ ! -d "$ghidra_home/support" ]; then
      echo "Ghidra install directory not found under ${ghidra}" >&2
      exit 1
    fi

    makeBinaryWrapper "${nodejs_24}/bin/node" "$out/bin/rea" \
      --add-flags "$out/lib/rea/scripts/rea.mjs" \
      --prefix PATH : "${
        lib.makeBinPath [
          nodejs_24
          ghidra
          rizin
          binutils
          gdb
          apktool
          android-tools
          wireshark-cli
          mitmproxy
          sigrok-cli
          jdk25
          unzip
          file
        ]
      }" \
      --set-default GHIDRA_INSTALL_DIR "$ghidra_home" \
      --set-default REA_OBJDUMP_COMMAND "${binutils}/bin/objdump" \
      --set-default REA_RIZIN_COMMAND "${rizin}/bin/rizin" \
      --set-default REA_GDB_COMMAND "${gdb}/bin/gdb" \
      --set-default REA_APKTOOL_COMMAND "${apktool}/bin/apktool" \
      --set-default REA_ADB_PATH "${android-tools}/bin/adb" \
      --set-default REA_TSHARK_COMMAND "${wireshark-cli}/bin/tshark" \
      --set-default REA_MITMDUMP_COMMAND "${mitmproxy}/bin/mitmdump" \
      --set-default REA_JADX_MCP_JAR "$out/share/jadx-headless-mcp/jadx-headless-mcp.jar"

    runHook postInstall
  '';

  meta = {
    description = "MCP server and CLI for reverse engineering binaries, packages, and runtime behavior";
    homepage = "https://github.com/morluto/rea";
    license = lib.licenses.mit;
    mainProgram = "rea";
    platforms = lib.platforms.linux;
  };
})
