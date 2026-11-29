#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=lib.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"
cd "$repo_root"

suspects=""
while IFS= read -r path; do
  [[ -f "$path" ]] || continue
  if [[ "/$path" == */overlay* ]] || grep -qE 'nixpkgs[.]overlays|[.]overlays[[:space:]]*=' "$path"; then
    suspects="$suspects $path"
  fi
done < <(git diff --name-only --no-renames HEAD -- '*.nix')
[[ -n "$suspects" ]] || exit 0

printf 'WARN overlays: Changed files mention an overlay:%s\n' "$suspects" >&2
printf '%s\n' 'INFO overlays: Dependent derivations may change. See docs/development.md#overlay-impact for a controlled comparison.' >&2
