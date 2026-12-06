set working-directory := "../.."

[doc('Rewrite source formatting without activating the system.')]
fmt: _source-ready
  nix fmt

[doc('Check formatting, static diagnostics, and repository rules without editing source or activating the system.')]
lint: _source-ready
  @scripts/sh/module-layout.sh
  @check-comments
  @just repo _tracked-files '*.nix' | xargs -0 -r nix fmt -- --no-cache --fail-on-change
  @just repo _tracked-files '*.nix' | xargs -0 -r nixf-diagnose
  @statix check --config project/statix.toml
  @just repo _tracked-files '*.sh' | xargs -0 -r shellcheck -x --source-path=SCRIPTDIR
  @git diff --check HEAD
  @scripts/sh/overlay-advisory.sh

[doc('Run Nix flake checks and build declared checks without editing source or activating the system.')]
check: _source-ready
  @nix flake check --no-update-lock-file --no-write-lock-file

[doc('Update registered non-flake package recipes and PiliPlus locks, then format source; do not activate the system.')]
pkg-update:
  scripts/sh/update.sh pkg

[doc('Update flake inputs and registered packages, sync PiliPlus locks, format and check source; do not activate the system.')]
update *inputs:
  scripts/sh/update.sh all {{inputs}}

# Check broken symlinks, but not unstaged deletions still present in the index.
_tracked-files PATTERN:
  @git ls-files -z -- {{quote(PATTERN)}} | \
    xargs -0 -r sh -c 'for path; do if [ -e "$path" ] || [ -L "$path" ]; then printf "%s\0" "$path"; fi; done' sh

_source-ready:
  @untracked="$(git ls-files --others --exclude-standard)" || exit "$?"; \
    if [ -n "$untracked" ]; then \
      printf 'Untracked files must be explicitly tracked, moved out, or ignored before checking:\n%s\n' "$untracked" >&2; \
      exit 1; \
    fi
