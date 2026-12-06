#!/bin/sh
# platform: host-agnostic -- cgo external link against the 10.9 SDK via go126's CC wrapper (go126-cross on Linux, go126 on a Mac)
# Build the docker-buildx CLI plugin -> $OUT/docker-buildx, the same way as docker-compose: the go126
# toolchain's default CC wrapper (go.env) forces the darwin/amd64 min-10.9 target + SDK and links the
# legacy-support shim on the external link. Upstream builds with cgo off; we take the link path compose
# already proved on 10.9.
# Args: SRC OUT GO REF DIGEST   (DIGEST: the pinned commit, stamped as the revision like upstream does)
set -eu
SRC=$1; OUT=$2; GO=$3; REF=$4; DIGEST=$5
mkdir -p "$OUT"
cd "$SRC"
unset CC
export CGO_ENABLED=1 GOARCH=amd64 GOTOOLCHAIN=local
# Reproducible across hosts (see build_docker_compose.sh).
export CGO_CFLAGS="-O2 -g -ffile-prefix-map=$PWD=/src -ffile-prefix-map=$(pwd -P)=/src"
PKG=github.com/docker/buildx   # a v0 module: no major-version suffix to derive from go.mod
"$GO" build -trimpath -ldflags "-linkmode=external -X github.com/docker/buildx/version.Version=$REF -X $PKG/version.Revision=$DIGEST -X $PKG/version.Package=$PKG" \
  -o "$OUT/docker-buildx" ./cmd/buildx
[ -f "$OUT/docker-buildx" ] || { echo "no docker-buildx binary produced" >&2; exit 1; }
echo "docker-buildx: $OUT/docker-buildx"
