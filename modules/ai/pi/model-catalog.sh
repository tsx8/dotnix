#!/usr/bin/env bash

usage() {
  printf '%s\n' \
    'Usage: nix run .#pi-model-catalog -- check' \
    '       nix run .#pi-model-catalog -- print [PROVIDER/ID ...]' >&2
}

mode=${1:-}
case "$mode" in
  check)
    if (( $# != 1 )); then usage; exit 2; fi
    ;;
  print) ;;
  -h|--help) usage; exit 0 ;;
  *) usage; exit 2 ;;
esac
shift

scratch=$(mktemp -d /tmp/pi-model-catalog.XXXXXXXX)
trap 'rm -rf -- "$scratch"' EXIT
mkdir "$scratch/home" "$scratch/work"
if (( $# )); then
  printf '%s\0' "$@" >"$scratch/extra"
else
  : >"$scratch/extra"
fi

(
  cd "$scratch/work"
  env -i HOME="$scratch/home" TMPDIR="$scratch" PI_OFFLINE=1 \
    DOTNIX_PI_MODEL_SNAPSHOT="$PI_MODEL_PROBE_SNAPSHOT" \
    DOTNIX_PI_MODEL_EXTRA="$scratch/extra" \
    DOTNIX_PI_MODEL_RESULT="$scratch/result.json" \
    "$PI_MODEL_PROBE_EXE" --offline --no-session --no-extensions --no-mcp --no-skills \
    --no-prompt-templates --no-themes --no-context-files -e "$PI_MODEL_PROBE_EXTENSION" --list-models \
    >"$scratch/pi.log" 2>&1
) || { cat "$scratch/pi.log" >&2; exit 1; }

# Pi can exit successfully after an extension load error.
if [[ ! -s "$scratch/result.json" ]]; then
  cat "$scratch/pi.log" >&2
  printf '%s\n' 'Pi did not produce a model catalog snapshot.' >&2
  exit 1
fi

if [[ "$mode" == print ]]; then
  cat "$scratch/result.json"
else
  diff -u --label model-catalog.json --label 'locked Pi model catalog' \
    "$PI_MODEL_PROBE_SNAPSHOT" "$scratch/result.json" || {
    printf '%s\n' 'Reconcile the drift using nix run .#pi-model-catalog -- print.' >&2
    exit 1
  }
fi
