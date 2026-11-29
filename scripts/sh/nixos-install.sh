#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=lib.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"

if [[ $# -ne 0 ]]; then
  echo "usage: $0" >&2
  exit 2
fi

cd "$repo_root"

configured_device="$(
  nix_readonly eval --raw \
    .#nixosConfigurations.maco.config.disko.devices.disk.system.device
)"

real_device="$(
  whole_disk_device "$configured_device" "configure a valid system disk in modules/machine/storage/layout.data.nix"
)" || exit 1

root_device="$(
  nix_readonly eval --raw \
    '.#nixosConfigurations.maco.config.fileSystems."/".device'
)"
boot_device="$(
  nix_readonly eval --raw \
    '.#nixosConfigurations.maco.config.fileSystems."/boot".device'
)"

require_mount /mnt "$root_device" "$real_device" /@root btrfs || exit 1
require_mount /mnt/home "$root_device" "$real_device" /@home btrfs || exit 1
require_mount /mnt/nix "$root_device" "$real_device" /@nix btrfs || exit 1
require_mount /mnt/boot "$boot_device" "$real_device" / vfat || exit 1

facter_enabled="$(
  nix_readonly eval \
    .#nixosConfigurations.maco.config.hardware.facter.enable
)"

if [[ "$facter_enabled" != "true" ]]; then
  echo "error: hardware Facter report is not enabled" >&2
  echo "run scripts/sh/facter.sh first" >&2
  exit 1
fi

machine_key="/mnt$(
  nix_readonly eval --raw .#nixosConfigurations.maco.config.sops.age.keyFile
)"

if ! sudo test -s "$machine_key"; then
  echo "error: machine SOPS identity is missing or empty:" >&2
  echo "  $machine_key" >&2
  echo "run scripts/sh/secrets.sh first" >&2
  exit 1
fi

key_owner="$(
  sudo stat -c '%U' "$machine_key"
)"

if [[ "$key_owner" != "root" ]]; then
  echo "error: machine SOPS identity must be owned by root" >&2
  exit 1
fi

key_mode="$(
  sudo stat -c '%a' "$machine_key"
)"

case "$key_mode" in
  600|440)
    ;;
  *)
    echo "error: unexpected machine identity permissions: $key_mode" >&2
    echo "expected 600 during installation or 440 after system activation" >&2
    exit 1
    ;;
esac

sops="$(build_tool sops)/bin/sops"

echo "Verifying machine identity can decrypt secrets.yaml..."

sudo env \
  HOME=/root \
  SOPS_AGE_KEY_FILE="$machine_key" \
  "$sops" --config "$repo_root/modules/machine/identity/.sops.yaml" \
  decrypt "$repo_root/modules/machine/identity/secrets.yaml" >/dev/null

nixos_install="$(build_tool nixos-install)/bin/nixos-install"

echo
echo "Installing NixOS..."
echo

sudo "$nixos_install" \
  --root /mnt \
  --flake "$repo_root#maco" \
  --no-channel-copy \
  --no-root-password
