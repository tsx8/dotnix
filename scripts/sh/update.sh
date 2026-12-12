#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

usage() { echo "usage: $0 pkg | all [flake-input...]" >&2; }

case ${1:-} in
  pkg) (($# == 1)) || { usage; exit 2; } ;;
  all) ;;
  *) usage; exit 2 ;;
esac
mode=$1
shift

# shellcheck source=lib.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"
cd -P -- "$repo_root"
repo_root=$PWD
package=t3code-nightly
recipe=modules/ai/t3code/release.nix
nightly_tag='\Av[0-9]+\.[0-9]+\.[0-9]+-nightly\.[0-9]{8}\.[0-9]+\z'

logs_dir=$(mktemp -d "${TMPDIR:-/tmp}/dotnix-update.XXXXXX")
logs_dir=$(realpath -e -- "$logs_dir")
stage=$logs_dir/stage
baseline=$stage/recipe.before
worker_pid=
keep_logs=0
cleanup() {
  if ((keep_logs)); then
    rm -rf -- "$stage"
    printf 'full logs: %s\n' "$logs_dir" >&2
  else
    rm -rf -- "$logs_dir"
  fi
}
trap cleanup EXIT

interrupt() {
  keep_logs=1
  local pid
  pid=${worker_pid:-$(jobs -p)}
  if [[ -n $pid ]]; then
    kill -TERM -- "-$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  fi
  printf 'interrupted (%s)\n' "$1" >&2
  exit "$2"
}
trap 'interrupt HUP 129' HUP
trap 'interrupt INT 130' INT
trap 'interrupt TERM 143' TERM

# Terminate the whole worker group: non-interactive background commands can ignore SIGINT.
set -m
run_step() {
  local name=$1 tries=$2 attempt status step_log
  shift 2
  for ((attempt = 1; attempt <= tries; attempt++)); do
    step_log=$logs_dir/$name.$attempt.log
    printf '%s (%d/%d)\n' "$name" "$attempt" "$tries"
    (set +m; "$@") >"$step_log" 2>&1 &
    worker_pid=$!
    status=0
    wait "$worker_pid" || status=$?
    if ((status >= 128)); then
      kill -TERM -- "-$worker_pid" 2>/dev/null || true
    fi
    worker_pid=
    tail -n 12 -- "$step_log"
    ((status != 0)) || return 0
    printf '%s failed (exit %d)\n' "$name" "$status" >&2
    if ((status != 75 || attempt == tries)); then
      keep_logs=1
      return "$status"
    fi
    sleep 2 || { keep_logs=1; return 1; }
  done
}

update_flake() {
  nix flake update -- "$@" || return $?
  # Nix warns rather than failing on an unknown input.
  if grep -Fq 'does not match any input of this flake' "$logs_dir/flake.1.log"; then return 2; fi
}

check_recipe() {
  if [[ ! -f $recipe || -L $recipe || $(realpath -e -- "$recipe") != "$PWD/$recipe" ]]; then
    printf 'expected a regular recipe without symlinks: %s/%s\n' "$PWD" "$recipe" >&2
    return 1
  fi
}

snapshot_paths() {
  local path parent
  git ls-files --deduplicate -z -- . ':(exclude)modules/machine/identity' |
    while IFS= read -r -d '' path; do
      parent=$path
      while [[ $parent == */* ]]; do
        parent=${parent%/*}
        if [[ -L $parent ]]; then
          printf 'refusing to snapshot %q through symlink %q\n' "$path" "$parent" >&2
          exit 1
        fi
      done
      if [[ -L $path || -f $path ]]; then
        printf '%s\0' "$path" || exit 1
      elif [[ -e $path ]]; then
        printf 'unexpected type for tracked path %q\n' "$path" >&2
        exit 1
      fi
    done
}

snapshot() {
  local path target vars var
  vars=$(git rev-parse --local-env-vars) || return 1
  while IFS= read -r var; do unset "$var"; done <<<"$vars"
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_ATTR_NOSYSTEM=1
  [[ $(git rev-parse --show-toplevel) == "$repo_root" ]] || return 1
  git ls-files --error-unmatch -- "$recipe" >/dev/null || return 1
  path=$(git ls-files --unmerged -- "$recipe") || return 1
  if [[ -n $path ]]; then
    printf 'resolve the conflict in %s before updating\n' "$recipe" >&2
    return 1
  fi

  rm -rf -- "$stage/tree" && mkdir -p -- "$stage/tree" || return 1
  # Copy tracked working files rather than HEAD so the updater sees local edits.
  snapshot_paths |
    tar --no-recursion --null -T - -cf - | tar -C "$stage/tree" -xf - || return 1
  cd -P -- "$stage/tree" || return 1
  check_recipe || return 1
  find . -type l -print0 >"$stage/links" || return 1
  while IFS= read -r -d '' path; do
    IFS= read -r -d '' target < <(realpath -mz -- "$path") || return 1
    if [[ $target != "$PWD" && $target != "$PWD/"* ]]; then
      printf 'refusing to run the updater with symlink %q outside its copy\n' "$path" >&2
      return 1
    fi
  done <"$stage/links"

  git init -q --template= && mkdir -- .git/info || return 1
  # Compare the actual recipe bytes, not content transformed by Git attributes.
  printf '* -text -crlf -ident -filter -working-tree-encoding\n' >.git/info/attributes || return 1
  git -c core.fileMode=true add --force -A
}

read_pin() {
  nix_readonly eval --json ".#$package" \
    --apply 'p: { inherit (p) version drvPath; inherit (p.src) tag outputHash; }'
}

latest_nightly() {
  local auth=() payload tags status
  if [[ -n ${GITHUB_TOKEN:-} ]]; then auth=(-H @-); fi
  payload=$(printf 'Authorization: Bearer %s\n' "${GITHUB_TOKEN:-}" |
    curl --disable -fsS --max-time 60 "${auth[@]}" \
      'https://api.github.com/repos/pingdotgg/t3code/releases?per_page=100') || {
    status=$?
    if ((status >= 128)); then return "$status"; fi
    return 75
  }
  tags=$(jq -ers --arg pattern "$nightly_tag" '
    if length == 1 and (.[0] | type == "array")
    then .[0][] | .tag_name | strings | select(test($pattern))
    else error("invalid release response") end
  ' <<<"$payload") || return 1
  printf '%s\n' "$tags" | sort -V | tail -n1
}

recipe_mode() { stat -c %a -- "$1"; }

matches_original() {
  local path=$1 mode=$2 current_mode
  current_mode=$(recipe_mode "$path") || return 1
  [[ $current_mode == "$mode" ]] && cmp -s -- "$path" "$baseline"
}

publish_recipe() (
  local file_mode=$1 dst=${recipe##*/} tmp=
  cd -P -- "$repo_root" && check_recipe || return 1
  cd -P -- "${recipe%/*}" || return 1
  [[ $PWD == "$repo_root/${recipe%/*}" ]] || return 1
  trap 'if [[ -n $tmp ]]; then rm -f -- "$tmp"; fi' EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
  tmp=$(mktemp -- "./.$dst.XXXXXX") || return 1
  cp -- "$stage/tree/$recipe" "$tmp" && chmod -- "$file_mode" "$tmp" || return 1
  if [[ ! . -ef $repo_root/${recipe%/*} || -L $dst || ! -f $dst ]] ||
    ! matches_original "$dst" "$file_mode"; then
    printf 'refusing to overwrite a concurrent edit to %s\n' "$recipe" >&2
    return 1
  fi
  mv -T -- "$tmp" "$dst"
)

update_nightly() {
  local before tag hash latest newer old_tree new_tree after path original_mode status
  # The copy's .envrc is not authorized, but the inherited devShell PATH already supplies the tools.
  unset BASH_ENV
  export NIX_CONFIG="$NIX_CONFIG"$'\naccept-flake-config = false'
  check_recipe && snapshot || return 1
  if [[ ! -e $baseline ]]; then
    cp -p -- "$recipe" "$baseline" || return 1
  fi
  original_mode=$(recipe_mode "$baseline") || return 1
  if ! matches_original "$recipe" "$original_mode"; then
    printf 'refusing to retry after a concurrent edit to %s\n' "$recipe" >&2
    return 1
  fi
  old_tree=$(git write-tree) && cp -- .git/index "$stage/original.index" || return 1
  before=$(read_pin) || return $?
  tag=$(jq -ers --arg pattern "$nightly_tag" '
    select(length == 1) | .[0] | .tag | strings | select(test($pattern))
  ' <<<"$before") || {
    printf 'expected a pinned T3 Code Nightly tag\n' >&2
    return 1
  }
  hash=$(jq -ers 'select(length == 1) | .[0].outputHash | strings | select(length > 0)' <<<"$before") || return 1
  latest=$(latest_nightly) || {
    status=$?
    printf 'could not determine the latest T3 Code Nightly release\n' >&2
    return "$status"
  }
  if [[ $latest == "$tag" ]]; then
    printf '%s is already pinned to %s\n' "$package" "$tag"
    return 0
  fi
  newer=$(printf '%s\n' "$tag" "$latest" | sort -Vu | tail -n1) || return $?
  if [[ $newer != "$latest" ]]; then
    printf 'refusing to replace the pinned tag %s with %s: the API tag is not newer\n' "$tag" "$latest" >&2
    return 1
  fi

  # nix-update prefetches subpackages even when the release has not changed.
  nix-update "$package" --flake --version="${latest#v}" --override-filename "$recipe" \
    --subpackage resourceMonitor --subpackage hyprlandSnapShot --subpackage kdeSnapShot || {
    status=$?
    if ((status >= 128)); then return "$status"; fi
    printf 'nix-update failed (exit %d)\n' "$status" >&2
    return 75
  }
  check_recipe || return 1
  if [[ $(recipe_mode "$recipe") != "$original_mode" ]]; then
    printf 'refusing a permission change to %s\n' "$recipe" >&2
    return 1
  fi
  after=$(read_pin) || return $?
  if ! jq -es --arg tag "$latest" --arg hash "$hash" '
    length == 1 and (.[0] |
      .tag == $tag and .version == ($tag | ltrimstr("v"))
      and (.outputHash | type == "string" and length > 0) and .outputHash != $hash)
  ' <<<"$after" >/dev/null; then
    printf 'the candidate must evaluate to %s with a new source hash\n' "$latest" >&2
    return 1
  fi

  # Review against the original index even if the updater staged changes in its copy.
  export GIT_INDEX_FILE="$stage/original.index"
  git ls-files --others -z >"$stage/others" || return 1
  if IFS= read -r -d '' path <"$stage/others"; then
    printf 'refusing to bring back new path %q\n' "$path" >&2
    return 1
  fi
  git -c core.fileMode=true add -u || return 1
  new_tree=$(git write-tree) || return 1
  git diff --no-renames --name-status -z "$old_tree" "$new_tree" -- >"$stage/paths" || return 1
  if ! printf 'M\0%s\0' "$recipe" | cmp -s -- - "$stage/paths"; then
    printf 'only edits to %s are allowed and a new release must change it\n' "$recipe" >&2
    git diff --no-renames --name-status "$old_tree" "$new_tree" -- >&2
    return 1
  fi
  publish_recipe "$original_mode" || return $?
  printf '%s: %s -> %s\n' "$package" "$tag" "$latest"
}

if [[ $mode == all ]]; then
  run_step flake 1 update_flake "$@"
fi
run_step "$package" 2 update_nightly
run_step format 1 just repo fmt
if [[ $mode == all ]]; then
  run_step lint 1 just repo lint
  run_step check 1 just repo check
fi
