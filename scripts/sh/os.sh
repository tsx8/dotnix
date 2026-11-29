#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=lib.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"

if [[ $# -gt 1 ]]; then
  echo "usage: os.sh [label]" >&2
  exit 2
fi
cd "$repo_root"

label="${1-}"
if [ -z "$label" ]; then
  label="$("$repo_root/scripts/sh/worktree-label.sh")"
fi

echo "label: $label"
export NIXOS_LABEL="$label"
exec nh os switch --hostname maco --ask --impure --no-update-lock-file --no-write-lock-file .#maco
