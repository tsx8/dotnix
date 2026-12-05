#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=lib.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"

cd "$repo_root"
report="hosts/maco/facter.json"
tmp="$(mktemp "${report%/*}/.facter.json.XXXXXX")"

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
echo "  $repo_root/$report"
echo
git diff --stat -- "$report"
