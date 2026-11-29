{ inputs, ... }:
{
  perSystem =
    { pkgs, config, ... }:
    let
      # A Python interpreter or application listed directly exports its site-packages as PYTHONPATH.
      python = pkgs.writeShellScriptBin "python3" ''
        exec ${pkgs.python3}/bin/python3 "$@"
      '';
      nixUpdate = pkgs.writeShellScriptBin "nix-update" ''
        exec ${inputs.nix-update.packages.${pkgs.system}.nix-update}/bin/nix-update "$@"
      '';
      lintPython = pkgs.python3.withPackages (ps: [
        ps.pygments
        ps.unidiff
      ]);
      mcpDotnixCli = pkgs.writeShellScriptBin "mcp-dotnix" ''
        exec "${config.packages.mcp-dotnix}/bin/mcp-dotnix" "$@"
      '';
      mcpNixosCli = pkgs.writeShellScriptBin "mcp-nixos" ''
        exec "${config.packages.mcp-nixos}/bin/mcp-nixos" "$@"
      '';
    in
    {
      formatter = pkgs.nixfmt-tree;

      packages = {
        inherit (pkgs) nixos-install;
      };

      devShells.default = pkgs.mkShell {
        packages = [
          pkgs.just
          pkgs.nh

          pkgs.curl
          pkgs.jq
          pkgs.yq-go
          python
          pkgs.nix-prefetch-git

          pkgs.nixfmt-tree
          pkgs.nixf-diagnose
          pkgs.statix
          pkgs.shellcheck
          (pkgs.writeShellScriptBin "check-comments" ''
            exec ${lintPython.interpreter} -I ${./comment-check.py} "$@"
          '')
          nixUpdate

          mcpDotnixCli
          mcpNixosCli
        ];
      };
    };
}
