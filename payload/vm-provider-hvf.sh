# platform: macOS-only -- Mavergreen Hypervisor (HVFService) + QEMU
# vm-provider-hvf.sh -- everything Container Tools knows about the HVF + QEMU VM provider.
# Implements the same vm_* interface as vm-provider-fusion.sh.
# Needs from common: MACHDIR, MACHINE, CT_HOME (optional), log.
#
# The interface:
#   vm_provider_name            the provider's name, for messages
#   vm_provider_present         the provider is installed
#   vm_create_args              docker-machine create's driver arguments, shell-quoted (boots $ISO)
#   vm_pid                      the running VM's process id, or nothing
#   vm_suspended                the VM is suspended (it resumes from saved state)
#   vm_paused_for_host_disk     the provider paused the VM because the Mac's disk is full
#   vm_size                     "MB CPUS" as configured; a value it can't read is empty
#   vm_size_source              a word naming where vm_size reads from (resource-status's source=)
#   vm_set_size MB CPUS         configure a stopped, not suspended VM; fails otherwise
#   vm_boot_disk_kb MB          KB of the Mac's disk a power-on at MB uses
#   vm_prepare                  bring a stopped VM's configuration up to what Container Tools needs
#   vm_live_resize_ready        the VM's configuration allows growing it while it runs
#   vm_live_memory_max_mb       the most memory a live grow can reach for this boot, or nothing (no cap known)
#   vm_hot_add_memory MB        grow the running VM's memory to MB (prints the provider's reason on failure)
#   vm_hot_add_cpus N           grow the running VM's CPUs to N (likewise)
#   vm_disk_sectors             the VM disk's size in 512-byte sectors, or why it can't be grown and fail
#   vm_grow_disk GB             grow the stopped VM's disk to GB

_hvf_dir() { echo "$MACHDIR/$MACHINE"; }
_hvf_cfg() { echo "$MACHDIR/$MACHINE/config.json"; }
_hvf_pidfile() { echo "$MACHDIR/$MACHINE/qemu.pid"; }
_hvf_disk() { echo "$MACHDIR/$MACHINE/disk.raw"; }
_hvf_qemu() {
  for _q in "${HVF_QEMU_PATH:-}" "${CT_HOME:+$CT_HOME/../bin/qemu-system-x86_64}" "${CT_HOME:+$CT_HOME/../qemu/bin/qemu-system-x86_64}" "$HOME/qemu/qemu-system-x86_64"; do
    [ -n "$_q" ] && [ -x "$_q" ] && { echo "$_q"; return 0; }
  done
  command -v qemu-system-x86_64 2>/dev/null || return 1
}

vm_provider_name() { echo "Hypervisor for Mavericks"; }
vm_provider_present() {
  [ "${MAVERICKS_DOCKER_HVF_PRESENT:-}" = 0 ] && return 1
  [ "${MAVERICKS_DOCKER_HVF_PRESENT:-}" = 1 ] && return 0
  _hvf_qemu >/dev/null 2>&1 || return 1
  ioreg -c HVFService 2>/dev/null | grep -q 'HVFService' && return 0
  [ -d /Library/Extensions/hypervisor.kext ] && [ -d /Library/Frameworks/Hypervisor.framework ]
}
vm_create_args() { printf "%s '%s'\n" '-d hvf --hvf-boot2docker-url' "$ISO"; }

vm_pid() {
  _p=$(cat "$(_hvf_pidfile)" 2>/dev/null)
  case "$_p" in ''|*[!0-9]*) return 0 ;; esac
  kill -0 "$_p" 2>/dev/null && echo "$_p" || true
}
vm_suspended() { return 1; }
vm_paused_for_host_disk() { return 1; }

vm_size() {
  _cfg=$(_hvf_cfg)
  [ -f "$_cfg" ] || { echo " "; return 0; }
  _m=$(sed -n 's/.*"Memory" *: *\([0-9][0-9]*\).*/\1/p' "$_cfg" 2>/dev/null | head -1)
  _c=$(sed -n 's/.*"CPU" *: *\([0-9][0-9]*\).*/\1/p' "$_cfg" 2>/dev/null | head -1)
  echo "$_m $_c"
}
vm_size_source() { echo hvf; }
vm_set_size() { # MB CPUS -- only for a stopped VM
  _cfg=$(_hvf_cfg); _tmp="$_cfg.ct-tmp"
  [ -f "$_cfg" ] && [ -z "$(vm_pid)" ] || return 1
  sed -e "s/\"Memory\" *: *[0-9][0-9]*/\"Memory\": $1/" \
      -e "s/\"CPU\" *: *[0-9][0-9]*/\"CPU\": $2/" "$_cfg" > "$_tmp" \
    && cat "$_tmp" > "$_cfg"
  rm -f "$_tmp"
}
# QEMU + HVF wires guest RAM in memory rather than allocating a memsize-sized .vmem on disk.
vm_boot_disk_kb() { echo 0; }
vm_prepare() { return 0; }
vm_live_resize_ready() { return 1; }
vm_live_memory_max_mb() { return 0; }
vm_hot_add_memory() { echo "Live memory hot-add is not supported under Hypervisor; restart to resize."; return 1; }
vm_hot_add_cpus() { echo "Live CPU hot-add is not supported under Hypervisor; restart to resize."; return 1; }

vm_disk_sectors() {
  _d=$(_hvf_disk)
  [ -f "$_d" ] || { echo "Couldn't find the VM's raw disk image."; return 1; }
  _b=$(stat -c %s "$_d" 2>/dev/null || stat -f %z "$_d" 2>/dev/null)
  case "$_b" in ''|*[!0-9]*) echo "Couldn't read the size of the VM's disk."; return 1 ;; esac
  echo $(( _b / 512 ))
}
vm_grow_disk() {
  _d=$(_hvf_disk)
  [ -f "$_d" ] && [ -z "$(vm_pid)" ] || return 1
  dd if=/dev/zero of="$_d" bs=1 count=0 seek="$(( $1 * 1024 * 1024 * 1024 ))" 2>/dev/null
}
