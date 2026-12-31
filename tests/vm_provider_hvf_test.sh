#!/bin/sh
# platform: host-agnostic
# Unit tests for payload/vm-provider-hvf.sh and HVF-vs-Fusion auto-selection in docker-machine-common.sh.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
D=$(mktemp -d "${TMPDIR:-/tmp}/hvf-provider-test.XXXXXX")
trap 'rm -rf "$D"' EXIT
fail() { echo "vm_provider_hvf_test: FAIL: $*" >&2; exit 1; }

export MACHDIR="$D/machines"
export MACHINE="ct-test"
export ISO="$D/boot2docker.iso"
mkdir -p "$MACHDIR/$MACHINE"
cat > "$MACHDIR/$MACHINE/config.json" <<'JSON'
{
  "DriverName": "hvf",
  "Driver": {
    "Memory": 2048,
    "CPU": 2,
    "DiskSize": 20000
  }
}
JSON

# Source vm-provider-hvf.sh directly
. "$ROOT/payload/vm-provider-hvf.sh"

[ "$(vm_provider_name)" = "Hypervisor for Mavericks" ] || fail "wrong provider name"
[ "$(vm_size_source)" = "hvf" ] || fail "wrong size source"
[ "$(vm_boot_disk_kb 2048)" = "0" ] || fail "boot disk kb should be 0"
! vm_suspended || fail "vm_suspended should be false"
! vm_paused_for_host_disk || fail "vm_paused_for_host_disk should be false"
! vm_live_resize_ready || fail "vm_live_resize_ready should be false"
[ -z "$(vm_pid)" ] || fail "vm_pid should be empty when stopped"

# Size read and update
[ "$(vm_size)" = "2048 2" ] || fail "vm_size expected '2048 2', got '$(vm_size)'"
vm_set_size 4096 4 || fail "vm_set_size failed"
[ "$(vm_size)" = "4096 4" ] || fail "vm_size after set expected '4096 4', got '$(vm_size)'"

# Create args include -d hvf and ISO path
case "$(vm_create_args)" in
  *"-d hvf --hvf-boot2docker-url"*"$ISO"*) ;;
  *) fail "unexpected vm_create_args: $(vm_create_args)" ;;
esac

# Disk sectors and sparse grow
dd if=/dev/zero of="$MACHDIR/$MACHINE/disk.raw" bs=1 count=0 seek=$((1024 * 1024 * 1024)) 2>/dev/null
[ "$(vm_disk_sectors)" = "2097152" ] || fail "expected 2097152 sectors, got $(vm_disk_sectors)"
vm_grow_disk 2 || fail "vm_grow_disk failed"
[ "$(vm_disk_sectors)" = "4194304" ] || fail "expected 4194304 sectors after grow, got $(vm_disk_sectors)"

# Auto-selection in docker-machine-common.sh:
# 1) HVF present + hvf config -> selects hvf
_sel=$(MAVERICKS_DOCKER_COMMON="$ROOT/payload/docker-machine-common.sh" \
       MAVERICKS_DOCKER_MACHDIR="$MACHDIR" MAVERICKS_DOCKER_MACHINE="$MACHINE" \
       MAVERICKS_DOCKER_HVF_PRESENT=1 MAVERICKS_DOCKER_FUSION_PRESENT=1 \
       sh -c '. "$MAVERICKS_DOCKER_COMMON"; vm_size_source')
[ "$_sel" = "hvf" ] || fail "expected auto-select hvf, got $_sel"

# 2) HVF absent -> falls back to fusion (vmx)
_sel=$(MAVERICKS_DOCKER_COMMON="$ROOT/payload/docker-machine-common.sh" \
       MAVERICKS_DOCKER_MACHDIR="$MACHDIR" MAVERICKS_DOCKER_MACHINE="$MACHINE" \
       MAVERICKS_DOCKER_HVF_PRESENT=0 MAVERICKS_DOCKER_FUSION_PRESENT=1 \
       sh -c '. "$MAVERICKS_DOCKER_COMMON"; vm_size_source')
[ "$_sel" = "vmx" ] || fail "expected fallback to vmx when HVF absent, got $_sel"

# 3) Existing vmwarefusion machine -> stays on fusion even when HVF is present
mkdir -p "$MACHDIR/legacy-fusion"
echo '{"DriverName": "vmwarefusion"}' > "$MACHDIR/legacy-fusion/config.json"
_sel=$(MAVERICKS_DOCKER_COMMON="$ROOT/payload/docker-machine-common.sh" \
       MAVERICKS_DOCKER_MACHDIR="$MACHDIR" MAVERICKS_DOCKER_MACHINE="legacy-fusion" \
       MAVERICKS_DOCKER_HVF_PRESENT=1 MAVERICKS_DOCKER_FUSION_PRESENT=1 \
       sh -c '. "$MAVERICKS_DOCKER_COMMON"; vm_size_source')
[ "$_sel" = "vmx" ] || fail "expected existing fusion VM to stay on vmx, got $_sel"

echo "vm_provider_hvf_test: OK"
