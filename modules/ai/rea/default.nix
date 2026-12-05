{ config, inputs, ... }:
let
  packageFor = pkgs: config.flake.packages.${pkgs.stdenv.hostPlatform.system}.rea;
in
{
  perSystem = { pkgs, ... }: {
    packages.rea = pkgs.callPackage ./package.nix { };
  };

  flake.modules = {
    nixos.rea = { pkgs, ... }: {
      environment.systemPackages = [ (packageFor pkgs) ];
    };

    homeManager.rea =
      { pkgs, ... }:
      let
        rea = packageFor pkgs;
        upstream = "${rea}/lib/rea/skills/reverse-engineer-anything";
        packs = "${inputs.rea-prompts}/Skills";
        awk = "${pkgs.gawk}/bin/awk";
        # REAP supplies the procedure, REA the mechanics; both stay verbatim
        # upstream, so only frontmatter and the routing section move.
        skill = pkgs.runCommand "reverse-engineering-skill" { } ''
          install -d "$out/references/reap"
          install -Dm644 ${./SKILL.md} "$out/SKILL.md"
          cp -R ${upstream}/references/. "$out/references/"

          if ! grep -qxF '## Route the target first' ${upstream}/SKILL.md; then
            echo "REA skill no longer splits at '## Route the target first'; update the assembly" >&2
            exit 1
          fi
          if ! grep -qxF '## Work summary-first' ${upstream}/SKILL.md; then
            echo "REA skill no longer splits at '## Work summary-first'; update the assembly" >&2
            exit 1
          fi

          ${awk} 'seen < 2 { if ($0 == "---") seen++; next } { print }' \
            ${upstream}/SKILL.md > upstream.tmp
          ${awk} -v mech="$out/rea-mechanisms.md" -v idx="$out/rea-tool-index.md" '
            /^## Route the target first$/ { routing = 1 }
            /^## Work summary-first$/ { routing = 0 }
            routing { print > idx }
            !routing { print > mech }
          ' upstream.tmp
          rm upstream.tmp

          if ! test -s "$out/rea-mechanisms.md" || ! test -s "$out/rea-tool-index.md"; then
            echo "REA skill split produced an empty document; update the assembly" >&2
            exit 1
          fi

          for pack in ${packs}/reap-*; do
            name="$(basename "$pack")"
            case "$name" in
              reap-00-* | reap-01-*) continue ;;
            esac
            ${awk} 'seen < 2 { if ($0 == "---") seen++; next } { print }' \
              "$pack/SKILL.md" > "$out/references/reap/$name.md"
          done

          if test -e "$out/references/reap/reap-00-install-and-verify.md"; then
            echo "REA setup guidance must not ship with this skill" >&2
            exit 1
          fi
          if test "$(find "$out" -name SKILL.md | wc -l)" -ne 1; then
            echo "Assembled skill must contain exactly one SKILL.md" >&2
            exit 1
          fi
        '';
      in
      {
        home.file.".agents/skills/reverse-engineering".source = skill;
      };

    homeManager.piMcpRea =
      { lib, pkgs, ... }:
      {
        dotnix.pi.mcpServers.rea = {
          command = lib.getExe (packageFor pkgs);
          args = [ "mcp" ];
          description = "Reverse engineering: decompile, trace features, and capture runtime evidence from binaries, packages, apps, and protocols.";
          exposure = "hidden";
          timeout = 900;
          toolExposure."*" = "deferred";
        };
      };
  };
}
