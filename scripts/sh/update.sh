#!/usr/bin/env bash
set -euo pipefail

usage() { echo "usage: $0 pkg | all [flake-input...]" >&2; }

if [[ ${1:-} != "pkg" && ${1:-} != "all" ]]; then
  usage
  exit 2
fi
mode=$1
shift
if [[ $mode == "pkg" && $# -gt 0 ]]; then
  usage
  exit 2
fi

# shellcheck source=lib.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"
cd -- "$repo_root"

logs_dir="$(mktemp -d "${TMPDIR:-/tmp}/dotnix-update.XXXXXX")"
keep_logs=0
failures=()
spinner_pid=
is_tty=0
[[ -t 1 ]] && is_tty=1
spin_frames=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')

cleanup() { ((keep_logs)) || rm -rf -- "$logs_dir"; }
trap cleanup EXIT
on_int() {
  keep_logs=1
  if [[ -n "$spinner_pid" ]]; then
    kill "$spinner_pid" 2>/dev/null || true
  fi
  printf '\ninterrupted; logs kept at %s\n' "$logs_dir"
  exit 130
}
trap on_int INT

filter_noise() {
  grep -vE \
    -e '^\$ ' \
    -e '^fetch ' \
    -e '^using netrc file' \
    -e 'using cached version' \
    -e '^warning: Git tree .* is dirty' \
    -e '^evaluating flake' \
    -e '^checking flake output' \
    -e '^checking derivation' \
    -e '^derivation evaluated to' \
    -e '^traversed ' \
    -e '^emitted ' \
    -e '^formatted ' \
    -e '^response body:' \
    -e '^\{"message":' \
    -
}

filter_stream() {
  filter_noise | grep -vE \
    -e '^Not updating version' \
    -e '^No changes detected' \
    -e '^warning: unable to download ' \
    -e '^Traceback \(most recent call last\):$' \
    -e '^  File "' \
    -e '^    ' \
    -e '^\.\.\.' \
    -
}

filter_log() { filter_noise <"$1" | grep -v '^$' || true; }

show_tail() { filter_log "$1" | tail -n 12 | sed 's/^/  /'; }
show_details() { filter_log "$1" | head -n 8 | sed 's/^/  /'; }

flake_snapshot() {
  jq -r '
    .nodes as $nodes
    | $nodes.root.inputs
    | to_entries[]
    | .key as $name
    | (.value | if type == "array" then .[0] else . end) as $id
    | select(($id | type) == "string" and ($id | startswith("follows") | not))
    | $nodes[$id].locked.rev // $nodes[$id].locked.lastModified // "?"
    | "\($name) \(.)"
  ' flake.lock 2>/dev/null || true
}

update_flake() {
  flake_snapshot >"$logs_dir/flake-lock-before"
  local rc=0
  nix flake update "$@" || rc=$?
  flake_snapshot >"$logs_dir/flake-lock-after"
  return "$rc"
}

flake_change_summary() {
  local before=$1 after=$2 log=$3
  local moved added n desc stale
  moved="$(
    join -j 1 <(sort "$before") <(sort "$after") |
      awk '
        function disp(v) {
          if (v ~ /^[0-9a-f]{40}$/) return substr(v, 1, 7)
          if (v ~ /^[0-9]{10}$/) return strftime("%Y-%m-%d", v, 1)
          return v
        }
        $2 != $3 { printf "  %s %s → %s\n", $1, disp($2), disp($3) }
      '
  )"
  added="$(
    comm -13 <(cut -d' ' -f1 "$before" | sort) <(cut -d' ' -f1 "$after" | sort) |
      sed 's/^/  +/; s/$/ new input/'
  )"
  n=$(grep -c . <<<"$moved" || true)
  n=$((n + $(grep -c . <<<"$added" || true)))
  if ((n > 0)); then desc="$n updated"; else desc="lock unchanged"; fi
  stale="$(grep -c 'using cached version' "$log" || true)"
  if [[ "$stale" =~ ^[0-9]+$ ]] && ((stale > 0)); then
    desc+="; $stale inputs kept cached revisions"
  fi
  printf 'ok (%s)\n' "$desc"
  if [[ -n "$moved" ]]; then printf '%s\n' "$moved"; fi
  if [[ -n "$added" ]]; then printf '%s\n' "$added"; fi
}

render_status() {
  local name=$1 log=$2 t0=$3 tag=$4
  local frame=0 cols avail line status
  cols=$(tput cols 2>/dev/null || echo 100)
  [[ "$cols" =~ ^[0-9]+$ ]] || cols=100
  ((cols < 20)) && cols=20
  avail=$((cols - ${#name} - 3))
  trap 'exit 0' TERM
  while :; do
    line="$(
      tail -c 4096 -- "$log" |
        tr '\r' '\n' |
        filter_stream |
        awk 'NF {l = $0} END {if (l) {gsub(/^[ \t]+|[ \t]+$/, "", l); print l}}' || true
    )"
    status="${spin_frames[frame++ % ${#spin_frames[@]}]} "
    if [[ -n "$line" ]]; then
      status+="$line"
    else
      status+="$((SECONDS - t0))s"
    fi
    if [[ -n "$tag" ]]; then status="$tag$status"; fi
    printf '\r%s: %.*s\e[K' "$name" "$avail" "$status"
    sleep 0.15
  done
}

# Run one package update on a copy of the tracked files and bring back only what it changed under
# packages/, so a failed update leaves the working tree as it was and a retry starts clean.
staged_update() {
  local stage path
  local changed=()
  local rc=0
  stage="$(mktemp -d "${TMPDIR:-/tmp}/dotnix-update-stage.XXXXXX")"
  staged_update_in "$stage" "$@" || rc=$?
  rm -rf -- "$stage"
  return "$rc"
}

staged_update_in() {
  local stage=$1
  local log=$2
  shift 2
  local path
  local changed=()
  git ls-files -z |
    while IFS= read -r -d '' path; do
      [[ -e $path || -L $path ]] && printf '%s\0' "$path"
    done |
    tar --null -T - -cf - | tar -C "$stage" -xf - || return 1
  (
    cd -- "$stage"
    git init -q
    git add -A
    git -c user.name=dotnix-update -c user.email=dotnix-update@localhost commit -qm snapshot
    # The stage's .envrc is a copy direnv never authorized, so the inherited BASH_ENV hook would
    # exit the wrapper shell before the command runs.
    env -u BASH_ENV "$@"
  ) >>"$log" 2>&1 || return $?
  while IFS= read -r -d '' path; do changed+=("$path"); done < <(
    cd -- "$stage" && git add -A && git diff --cached --name-only -z
  )
  for path in "${changed[@]}"; do
    if [[ $path != packages/* ]]; then
      printf 'refusing to bring back %s: the update changed a file outside packages/\n' "$path" >&2
      return 1
    fi
  done
  for path in "${changed[@]}"; do
    if [[ -e $stage/$path ]]; then
      mkdir -p -- "$(dirname -- "$path")"
      cp -- "$stage/$path" "$path"
    else
      rm -f -- "$path"
    fi
  done
  return 0
}

# nix-update re-prefetches every --subpackage source even when the version did not change, so
# skip it when the newest release matching the regex is already the pinned tag.
pkg_update() {
  local name=$1
  shift
  if pkg_up_to_date "$name" "$@"; then
    return 0
  fi
  staged_update "$logs_dir/$name.log" nix-update "$name" --flake "$@"
}

pkg_up_to_date() {
  local name=$1
  shift
  local regex="" limit=1000 tag url version latest
  [[ " $* " == *" --use-github-releases "* && " $* " == *" --version=unstable "* ]] || return 1
  while (($#)); do
    case $1 in
      --version-regex)
        regex=$2
        shift 2
        ;;
      --github-releases-limit)
        limit=$2
        shift 2
        ;;
      *)
        shift
        ;;
    esac
  done
  [[ -n $regex ]] || return 1
  tag=$(nix_readonly eval --raw ".#$name.src.tag" 2>/dev/null) || return 1
  url=$(nix_readonly eval --raw ".#$name.src.url" 2>/dev/null) || return 1
  version=$(nix_readonly eval --raw ".#$name.version" 2>/dev/null) || return 1
  [[ $url =~ ^https://github\.com/([^/]+)/([^/]+)/ ]] || return 1
  latest=$(
    github_release_tags "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "$limit" |
      grep -E -- "$regex" | sort -V | tail -n1 || true
  )
  [[ -n $latest && $latest == "$tag" ]] || return 1
  printf 'Not updating version, already %s\n' "$version"
}

github_release_tags() {
  local owner=$1 repo=$2 limit=$3 page=1 page_tags
  local tags=()
  local auth=()
  if [[ -n ${GITHUB_TOKEN:-} ]]; then auth=(-H "Authorization: Bearer $GITHUB_TOKEN"); fi
  while ((${#tags[@]} < limit)); do
    page_tags=$(
      curl -fsSL "${auth[@]}" \
        "https://api.github.com/repos/$owner/$repo/releases?per_page=100&page=$page" |
        jq -r '.[].tag_name'
    ) || return 1
    [[ -n $page_tags ]] || break
    mapfile -t page_tags <<<"$page_tags"
    tags+=("${page_tags[@]}")
    ((${#page_tags[@]} < 100)) && break
    page=$((page + 1))
  done
  ((${#tags[@]})) || return 1
  printf '%s\n' "${tags[@]}"
}

run_node() {
  local kind=$1 name=$2 retries=$3
  shift 3
  local log="$logs_dir/$name.log" tries=1 rc=0 i t0 tag
  local before_version="" before_src=""
  if [[ $kind == pkg ]]; then
    before_version=$(nix_readonly eval --raw ".#${name}.version" 2>/dev/null || true)
    before_src=$(nix_readonly eval --raw ".#${name}.src.drvPath" 2>/dev/null || true)
  fi
  ((retries > 0)) && tries=2
  ((is_tty)) || printf '%s: ' "$name"
  for ((i = 1; i <= tries; i++)); do
    if ((i > 1)); then
      ((is_tty)) || printf 'retrying '
      sleep 2
    fi
    : >"$log"
    t0=$SECONDS
    tag=""
    if ((i > 1)); then tag="retry $i/$tries "; fi
    rc=0
    if ((is_tty)); then
      render_status "$name" "$log" "$t0" "$tag" &
      spinner_pid=$!
    fi
    ( "$@" ) >>"$log" 2>&1 || rc=$?
    if ((is_tty)); then
      kill "$spinner_pid" 2>/dev/null || true
      wait "$spinner_pid" 2>/dev/null || true
      spinner_pid=
      printf '\r\e[K'
    fi
    if ((rc == 0)); then break; fi
  done
  if ((is_tty)); then printf '\r\e[K%s: ' "$name"; fi
  if ((rc != 0)); then
    printf 'FAILED (exit %d)\n' "$rc"
    show_tail "$log"
    failures+=("$name")
    return 0
  fi
  case $kind in
    flake)
      # Nix warns rather than failing on an unknown input.
      if grep -q "does not match any input of this flake" "$log"; then
        printf 'FAILED (unknown flake input)\n'
        grep -oP "warning: '\K[^']+(?=' does not match)" "$log" | sed 's/^/  /' || true
        failures+=("$name")
        return 0
      fi
      printf '%s\n' "$(flake_change_summary "$logs_dir/flake-lock-before" "$logs_dir/flake-lock-after" "$log")"
      ;;
    pkg)
      local m after_version after_src
      after_version=$(nix_readonly eval --raw ".#${name}.version" 2>/dev/null || true)
      after_src=$(nix_readonly eval --raw ".#${name}.src.drvPath" 2>/dev/null || true)
      if [[ -n $before_version && -n $before_src ]]; then
        if [[ -z $after_version || -z $after_src ]]; then
          printf 'FAILED (package does not evaluate after the update)\n'
          failures+=("$name")
          return 0
        fi
        if [[ $after_version != "$before_version" && $after_src == "$before_src" ]]; then
          printf 'FAILED (version %s -> %s but the source did not move; make src derive from version)\n' \
            "$before_version" "$after_version"
          failures+=("$name")
          return 0
        fi
      fi
      m="$(grep -oP 'Update \K.*(?= in )' "$log" | head -n1 || true)"
      if [[ -z "$m" ]]; then
        m="$(grep -oP 'Not updating version, already \K.*' "$log" | head -n1 || true)"
        if [[ -n "$m" ]]; then m="already $m"; fi
      fi
      printf 'ok%s\n' "${m:+ ($m)}"
      show_details "$log"
      ;;
    *)
      printf 'ok\n'
      show_details "$log"
      ;;
  esac
}

if [[ $mode == "all" ]]; then
  run_node flake "flake lock" 1 update_flake "$@"
fi

while read -r name extra || [[ -n "${name:-}" ]]; do
  [[ -z "$name" || "$name" == \#* ]] && continue
  # shellcheck disable=SC2086
  run_node pkg "$name" 1 pkg_update "$name" $extra
done < packages/update.list

run_node plain "piliplus lock" 1 scripts/sh/sync-piliplus-locks.sh
run_node plain "format" 0 just repo fmt

if [[ $mode == "all" ]]; then
  run_node plain "lint" 0 just repo lint
  run_node plain "test" 0 just repo test
fi

if ((${#failures[@]} > 0)); then
  keep_logs=1
  printf '\nfailed: %s\nfull logs: %s\n' "${failures[*]}" "$logs_dir"
  exit 1
fi
