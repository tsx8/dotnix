# shellcheck shell=bash
NIX_CONFIG="$(printf '%s\n%s\n' \
  "${NIX_CONFIG:-}" \
  'experimental-features = nix-command flakes')"
export NIX_CONFIG

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
export repo_root

nix_readonly() {
  local command=$1
  shift
  nix "$command" --no-update-lock-file --no-write-lock-file "$@"
}

build_tool() {
  nix_readonly build --no-link --print-out-paths ".#$1"
}

whole_disk_device() {
  local configured="$1" hint="${2:-}" real type problem=""

  if [[ "$configured" != /dev/disk/by-id/* ]]; then
    problem="$configured is not a persistent /dev/disk/by-id path"
  elif [[ ! -L "$configured" || ! -b "$configured" ]]; then
    problem="$configured is not a valid block-device symlink"
  else
    real="$(realpath "$configured")"
    type="$(lsblk -dnro TYPE "$real")"
    if [[ "$type" != disk ]]; then
      problem="$configured is not a whole disk: $real ($type)"
    fi
  fi
  if [[ -n "$problem" ]]; then
    echo "error: $problem" >&2
    if [[ -n "$hint" ]]; then
      echo "hint: $hint" >&2
    fi
    return 1
  fi
  printf '%s\n' "$real"
}

require_mount() {
  local path="$1" expected_device="$2" disk="$3" expected_root="$4" expected_type="$5"
  local source parent

  if ! source="$(findmnt --mountpoint "$path" --noheadings --raw --output SOURCE)"; then
    echo "error: $path is not mounted; run scripts/sh/disk.sh system first" >&2
    return 1
  fi
  source="${source%%\[*}"

  if [[ ! -b "$expected_device" || ! -b "$source" || "$(realpath "$source")" != "$(realpath "$expected_device")" ]]; then
    echo "error: $path is not mounted from $expected_device" >&2
    return 1
  fi

  parent="$(lsblk -dnro PKNAME "$(realpath "$expected_device")")"
  if [[ -z "$parent" || "$(realpath "/dev/$parent")" != "$disk" ]]; then
    echo "error: $path is not on the configured system disk" >&2
    return 1
  fi

  if [[ "$(findmnt --mountpoint "$path" --noheadings --raw --output FSROOT)" != "$expected_root" ||
        "$(findmnt --mountpoint "$path" --noheadings --raw --output FSTYPE)" != "$expected_type" ]]; then
    echo "error: $path has the wrong filesystem or subvolume" >&2
    return 1
  fi
}

mounted_system_disk() {
  local configured root real

  configured="$(
    nix_readonly eval --raw .#nixosConfigurations.maco.config.disko.devices.disk.system.device
  )"
  real="$(
    whole_disk_device "$configured" "configure a valid system disk in modules/machine/storage/layout.data.nix"
  )" || return 1
  root="$(
    nix_readonly eval --raw '.#nixosConfigurations.maco.config.fileSystems."/".device'
  )"
  require_mount /mnt "$root" "$real" /@root btrfs || return 1
  printf '%s\n' "$real"
}

require_unshadowed() {
  local host="$1" path="$2" target

  if [[ "$(realpath -m -- "$path")" != "$path" ]]; then
    echo "error: $path resolves to another location; files there would not land on the system disk" >&2
    return 1
  fi
  while IFS= read -r target; do
    if [[ "$target/" == "$host/"* && "$target" != "$host" &&
          ( "$target" == "$path" || "$path/" == "$target/"* ) ]]; then
      echo "error: $target is a separate mount; files under $path would not land on the system disk" >&2
      return 1
    fi
  done < <(findmnt -rn --output TARGET)
}
