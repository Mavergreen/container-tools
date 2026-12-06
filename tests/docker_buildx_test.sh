#!/bin/sh
# platform: host-agnostic
# docker-buildx is pinned like the other components and built like compose: the plugin entry point,
# cgo with the external link through go126's 10.9 wrapper, and buildx's own version stamp (so
# `docker buildx version` names the release, not "v0.0.0+unknown").
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
S="$ROOT/cmake/build_docker_buildx.sh"
V="$ROOT/components/docker-buildx/version"
fail() { echo "docker_buildx_test: $1" >&2; exit 1; }
[ -f "$S" ] || fail "build script missing"
[ -f "$V" ] || fail "pin missing"
grep -q '\./cmd/buildx' "$S" || fail "does not build ./cmd/buildx"
grep -q -- '-o "\$OUT/docker-buildx"' "$S" || fail "does not produce \$OUT/docker-buildx"
grep -q 'github.com/docker/buildx/version.Version=\$REF' "$S" || fail "version.Version stamp absent"
grep -q 'version.Revision=\$DIGEST' "$S" || fail "version.Revision stamp absent (the pinned commit, as upstream stamps it)"
grep -q 'CGO_ENABLED=1' "$S" || fail "not built with cgo (the proven 10.9 link path)"
grep -q -- '-linkmode=external' "$S" || fail "not linked externally through the 10.9 wrapper"
grep -qx 'REPO=https://github.com/docker/buildx.git' "$V" || fail "pin REPO wrong"
grep -q '^REF=v[0-9]' "$V" || fail "pin REF missing"
grep -Eq '^DIGEST=[0-9a-f]{40}$' "$V" || fail "pin DIGEST missing"
echo "docker_buildx_test: OK"
