#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=lib.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"

report="$repo_root/modules/machine/host/facter.json"

cd "$repo_root"

tmp="$(mktemp "$repo_root/modules/machine/host/.facter.json.XXXXXX")"

cleanup() {
  rm -f "$tmp"
}
trap cleanup EXIT

facter="$(build_tool nixos-facter)/bin/nixos-facter"

sudo "$facter" -o "$tmp"

if [[ ! -s "$tmp" ]]; then
  echo "error: nixos-facter produced an empty report" >&2
  exit 1
fi

mv "$tmp" "$report"
trap - EXIT

echo "Hardware report written to:"
echo "  $report"
echo
git diff --stat -- modules/machine/host/facter.json
