#!/bin/sh
# platform: host-agnostic
# The Containers pane's ctl verbs (containers, container, container-logs, container-shell), via a
# PATH stub for docker. The window only renders what these print.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
CTL="$ROOT/payload/docker-machine-ctl"
fail() { echo "docker_ctl_containers_test: FAIL: $*" >&2; exit 1; }
TAB=$(printf '\t')

setup() {
  WORK=$(mktemp -d "${TMPDIR:-/tmp}/container-tools-ctr.XXXXXX")
  BIN="$WORK/bin"; mkdir -p "$BIN"
  export HOME="$WORK/home"; mkdir -p "$HOME"
  export MAVERICKS_DOCKER_STATE_DIR="$WORK/state"
  export MAVERICKS_DOCKER_LOG="$WORK/log"
  export MAVERICKS_DOCKER_FUSION_PRESENT=1
  export MAVERICKS_DOCKER_COMMON="$ROOT/payload/docker-machine-common.sh"
  export DOCKER_LOG="$WORK/docker.args"; : > "$DOCKER_LOG"
  printf '#!/bin/sh\nexit 0\n' > "$BIN/notifyutil"; chmod +x "$BIN/notifyutil"
  printf '#!/bin/sh\n[ "$1" = status ] && echo Running\nexit 0\n' > "$BIN/docker-machine"; chmod +x "$BIN/docker-machine"
  OLDPATH=$PATH; PATH="$BIN:$PATH"
}
teardown() { PATH=$OLDPATH; rm -rf "$WORK"; }

# docker ps prints $PS_OUT (tab-separated, as asked); anything else is logged and succeeds, or exits
# $DOCKER_RC. context inspect answers the VM's endpoint.
stub_docker() {
  cat > "$BIN/docker" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$DOCKER_LOG"
case "$*" in
  *"context inspect"*) echo tcp://192.168.237.137:2376 ;;
  *" ps "*) [ -n "${PS_FAIL:-}" ] && { echo "Cannot connect to the Docker daemon" >&2; exit 1; }
           [ -n "${PS_HANG:-}" ] && sleep 30
           printf '%b' "${PS_OUT:-}" ;;
  *" logs "*) echo "log line out"; echo "log line err" >&2 ;;
esac
[ "${DOCKER_RC:-0}" = 0 ] || echo "Error response from daemon: stub refused" >&2
exit "${DOCKER_RC:-0}"
EOF
  chmod +x "$BIN/docker"
}

case_containers_lists_them() {
  setup; stub_docker
  export PS_OUT='0123456789ab\tweb-1\tnginx:1.25\trunning\tUp 7 minutes\t0.0.0.0:8080->80/tcp, :::8080->80/tcp\tshop\n'\
'ba9876543210\tdb-1\tpostgres:16\texited\tExited (0) 2 hours ago\t\tshop\n'\
'cafecafecafe\tlonely\tbusybox\trunning\tUp 1 second\t\t\n'
  out=$(sh "$CTL" containers) || fail "containers exit 0"
  [ "$(printf '%s\n' "$out" | sed -n 1p)" = "version 1" ] || fail "first line is 'version 1' (got: $out)"
  [ "$(printf '%s\n' "$out" | sed -n 2p)" = "0123456789ab${TAB}web-1${TAB}nginx:1.25${TAB}running${TAB}Up 7 minutes${TAB}0.0.0.0:8080->80/tcp, :::8080->80/tcp${TAB}shop${TAB}http://192.168.237.137:8080" ] \
    || fail "a published TCP port gives the VM's URL for it (got: $(printf '%s\n' "$out" | sed -n 2p))"
  [ "$(printf '%s\n' "$out" | sed -n 3p)" = "ba9876543210${TAB}db-1${TAB}postgres:16${TAB}exited${TAB}Exited (0) 2 hours ago${TAB}${TAB}shop${TAB}" ] \
    || fail "no published port, no URL (got: $(printf '%s\n' "$out" | sed -n 3p))"
  [ "$(printf '%s\n' "$out" | sed -n 4p)" = "cafecafecafe${TAB}lonely${TAB}busybox${TAB}running${TAB}Up 1 second${TAB}${TAB}${TAB}" ] \
    || fail "no Compose project, empty project field"
  [ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 4 ] || fail "one line per container"
  grep -q -- '--context mavericks ps -a' "$DOCKER_LOG" || fail "containers must ask the mavericks context for all containers"
  teardown
}

# Only a port published on all addresses or 0.0.0.0 is reachable at the VM's address; UDP isn't a web page.
# An address that merely ends in 0.0.0.0 is a specific address, not all of them.
case_containers_url_needs_all_addresses() {
  setup; stub_docker
  export PS_OUT='0123456789ab\tweb\tnginx\trunning\tUp\t10.0.0.0:8080->80/tcp\t\n'
  out=$(sh "$CTL" containers) || fail "containers exit 0"
  [ "$(printf '%s\n' "$out" | sed -n 2p | cut -f8)" = "" ] || fail "10.0.0.0 is not 0.0.0.0 (got: $out)"
  unset PS_OUT; teardown
}

case_containers_url_needs_a_tcp_port() {
  setup; stub_docker
  export PS_OUT='0123456789ab\tdns\tcoredns\trunning\tUp\t0.0.0.0:53->53/udp\t\n'\
'1123456789ab\tlocal\tnginx\trunning\tUp\t127.0.0.1:9000->80/tcp\t\n'
  out=$(sh "$CTL" containers) || fail "containers exit 0"
  printf '%s\n' "$out" | grep -q 'http://' && fail "no URL for a UDP port or one bound to 127.0.0.1 (got: $out)"
  teardown
}

case_containers_without_docker_fails() {
  setup; stub_docker; export PS_FAIL=1
  if out=$(sh "$CTL" containers 2>/dev/null); then fail "containers must fail when Docker doesn't answer"; fi
  [ -z "$out" ] || fail "nothing on stdout when Docker doesn't answer (got: $out)"
  unset PS_FAIL; teardown
}

case_containers_hang_is_bounded() {
  setup; stub_docker; export PS_HANG=1 MAVERICKS_DOCKER_CONTAINERS_TIMEOUT=2
  s=$(date +%s)
  if sh "$CTL" containers >/dev/null 2>&1; then fail "a hung docker ps must fail"; fi
  [ $(( $(date +%s) - s )) -le 6 ] || fail "containers must give up on a hung docker"
  unset PS_HANG MAVERICKS_DOCKER_CONTAINERS_TIMEOUT; teardown
}

case_container_actions() {
  setup; stub_docker
  for a in start stop restart; do
    sh "$CTL" container "$a" 0123456789ab >/dev/null || fail "container $a exit 0"
    grep -q -- "--context mavericks $a 0123456789ab\$" "$DOCKER_LOG" || fail "container $a runs docker $a"
  done
  # Remove keeps volumes (no -v): they can hold the user's data.
  sh "$CTL" container remove 0123456789ab >/dev/null || fail "container remove exit 0"
  grep -q -- '--context mavericks rm -f 0123456789ab$' "$DOCKER_LOG" || fail "container remove runs docker rm -f, keeping volumes"
  teardown
}

case_container_rejects_bad_input() {
  setup; stub_docker
  for args in "kill 0123456789ab" "start" "start web-1" "start 0123456789ab;rm" "start -f" "start 0123456789AB"; do
    # shellcheck disable=SC2086
    if sh "$CTL" container $args >/dev/null 2>&1; then fail "container $args must be refused"; fi
  done
  [ ! -s "$DOCKER_LOG" ] || fail "a refused container verb runs no docker (ran: $(cat "$DOCKER_LOG"))"
  teardown
}

case_container_failure_says_why() {
  setup; stub_docker; export DOCKER_RC=1
  if out=$(sh "$CTL" container stop 0123456789ab 2>/dev/null); then fail "a failed docker stop fails the verb"; fi
  printf '%s\n' "$out" | grep -q 'stub refused' || fail "a failed container verb says docker's reason on stdout (got: $out)"
  unset DOCKER_RC; teardown
}

case_container_logs() {
  setup; stub_docker
  out=$(sh "$CTL" container-logs 0123456789ab) || fail "container-logs exit 0"
  printf '%s\n' "$out" | grep -q 'log line out' || fail "logs include stdout"
  printf '%s\n' "$out" | grep -q 'log line err' || fail "logs include stderr"
  grep -q -- '--context mavericks logs --tail 1000 0123456789ab$' "$DOCKER_LOG" || fail "the last 1000 lines"
  if sh "$CTL" container-logs nope >/dev/null 2>&1; then fail "container-logs checks its ID"; fi
  teardown
}

case_container_shell() {
  setup; stub_docker
  sh "$CTL" container-shell 0123456789ab </dev/null >/dev/null || fail "container-shell exit 0"
  grep -q -- '--context mavericks exec -it 0123456789ab sh -c' "$DOCKER_LOG" || fail "container-shell runs an interactive shell in it"
  if sh "$CTL" container-shell 'x y' >/dev/null 2>&1; then fail "container-shell checks its ID"; fi
  teardown
}

case_containers_lists_them
case_containers_url_needs_a_tcp_port
case_containers_url_needs_all_addresses
case_containers_without_docker_fails
case_containers_hang_is_bounded
case_container_actions
case_container_rejects_bad_input
case_container_failure_says_why
case_container_logs
case_container_shell
echo "docker_ctl_containers_test: OK"
