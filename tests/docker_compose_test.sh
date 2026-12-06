#!/bin/sh
# platform: host-agnostic
# build_docker_compose.sh must stamp internal.Version via the module path read
# from go.mod, not a hardcoded major-version path (v2 -> v5 broke silently).
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
S="$ROOT/cmake/build_docker_compose.sh"
[ -f "$S" ] || { echo "docker_compose_test: script missing" >&2; exit 1; }
grep -q 'docker/compose/v[0-9]' "$S" \
  && { echo "docker_compose_test: hardcoded module major version in -X path" >&2; exit 1; }
grep -q 'go\.mod' "$S" \
  || { echo "docker_compose_test: module path not derived from go.mod" >&2; exit 1; }
grep -q 'internal\.Version' "$S" \
  || { echo "docker_compose_test: internal.Version stamp absent" >&2; exit 1; }
# compose finds plugins (buildx, for `docker compose build`) through its OWN copy of docker/cli's
# plugin manager, which the docker-cli patch never reaches: without this, compose falls back to the
# legacy builder. So the build vendors compose's modules, patches that copy, and builds from vendor/.
P="$ROOT/components/docker-compose/patches/0001-cli-plugins-beside-compose.patch"
[ -f "$P" ] || { echo "docker_compose_test: compose needs the patch that adds its own plugin directory" >&2; exit 1; }
grep -q '^+++ b/vendor/github.com/docker/cli/cli-plugins/manager/manager_unix.go' "$P" \
  || { echo "docker_compose_test: the patch must target compose's vendored docker/cli plugin manager" >&2; exit 1; }
grep -q '^+.*os\.Executable()' "$P" && grep -q '^+.*filepath\.EvalSymlinks' "$P" \
  && grep -q '^+.*filepath\.Dir(exe)' "$P" \
  || { echo "docker_compose_test: the patch must add the directory compose itself lives in, found through links" >&2; exit 1; }
! grep -q '^+.*/usr/local/mavergreen' "$P" \
  || { echo "docker_compose_test: the patch must not name /usr/local/mavergreen (the archive is relocatable)" >&2; exit 1; }
grep -q 'components/docker-compose/patches' "$S" && grep -q 'mod vendor' "$S" && grep -q -- '-mod=vendor' "$S" \
  || { echo "docker_compose_test: build_docker_compose.sh must vendor, apply compose's patches, and build -mod=vendor" >&2; exit 1; }
echo "docker_compose_test: OK"
