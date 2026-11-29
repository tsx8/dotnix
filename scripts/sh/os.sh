#!/usr/bin/env bash
set -euo pipefail

if [ "${1:-}" != "switch" ]; then
  echo "usage: os.sh switch [label]" >&2
  exit 2
fi

# shellcheck source=lib.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"
cd "$repo_root"

label="${2-}"
if [ -z "$label" ]; then
  label="$("$repo_root/scripts/sh/worktree-label.sh")"
fi

echo "label: $label"
export NIXOS_LABEL="$label"
exec nh os switch --hostname maco --ask --impure --no-update-lock-file --no-write-lock-file .#maco
