#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 0 ]]; then
  echo "usage: $0" >&2
  exit 2
fi

# shellcheck source=lib.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"
cd "$repo_root"
pkg_dir="packages/piliplus"

version="$(sed -n 's/^  version = "\([^"]*\)";$/\1/p' "$pkg_dir/package.nix" | head -1)"
if [[ -z "$version" ]]; then
  echo "error: cannot read version from $pkg_dir/package.nix" >&2
  exit 1
fi

lock_tmp="$(mktemp)"
hashes_tmp=""
trap 'rm -f -- "$lock_tmp"; [[ -z "$hashes_tmp" ]] || rm -f -- "$hashes_tmp"' EXIT

curl -fsSL --max-time 60 \
  "https://raw.githubusercontent.com/bggRGjQaUbCoE/PiliPlus/$version/pubspec.lock" \
  | yq eval --output-format=json --prettyPrint >"$lock_tmp"

if cmp -s -- "$lock_tmp" "$pkg_dir/pubspec.lock.json"; then
  exit 0
fi

nixpkgs_out="$(cd -- "$repo_root" && nix_readonly eval --impure --raw --expr '(builtins.getFlake (toString ./.)).inputs.nixpkgs.outPath')"
hashes_tmp="$(mktemp)"
# nix-prefetch-git resets HOME, where the inherited direnv hook looks for authorization.
env -u BASH_ENV python3 "$nixpkgs_out/pkgs/development/compilers/dart/fetch-git-hashes.py" \
  --input "$lock_tmp" --output "$hashes_tmp"

mv -- "$lock_tmp" "$pkg_dir/pubspec.lock.json"
mv -- "$hashes_tmp" "$pkg_dir/git-hashes.json"
trap - EXIT
echo "piliplus dependency locks changed for $version; review and rebuild."
