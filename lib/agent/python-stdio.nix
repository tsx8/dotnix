pkgs: package: {
  command = "${pkgs.coreutils}/bin/env";
  args = [
    "-u"
    "PYTHONPATH"
    (pkgs.lib.getExe package)
  ];
}
