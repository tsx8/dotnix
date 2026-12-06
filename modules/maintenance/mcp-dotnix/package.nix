{
  lib,
  iproute2,
  python3Packages,
  systemd,
  util-linux,
}:

python3Packages.buildPythonApplication {
  pname = "mcp-dotnix";
  version = (lib.importTOML ./pyproject.toml).project.version;
  pyproject = true;

  src = ./.;

  postPatch = ''
    substituteInPlace src/mcp_dotnix/core.py \
      --replace-fail '@systemctl@' '${lib.getExe' systemd "systemctl"}' \
      --replace-fail '@journalctl@' '${lib.getExe' systemd "journalctl"}' \
      --replace-fail '@lsblk@' '${lib.getExe' util-linux "lsblk"}' \
      --replace-fail '@ip@' '${lib.getExe' iproute2 "ip"}'
  '';

  build-system = [
    python3Packages.hatchling
  ];

  dependencies = [ python3Packages.fastmcp ];

  pythonImportsCheck = [
    "mcp_dotnix.server"
  ];

  meta = {
    description = "Read-only NixOS diagnostics for dotnix";
    mainProgram = "mcp-dotnix";
  };
}
