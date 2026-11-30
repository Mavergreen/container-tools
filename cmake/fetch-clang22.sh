#!/bin/sh
# platform: host-agnostic
#   usage: cmake/fetch-clang22.sh     prints the prefix of the clang22 release components/clang22/version pins, for
#          this host, through shipyard's fetch_clang22.sh: the Linux archive on Linux, the cross pkg on a modern
#          Mac, the native pkg on 10.9 (or the installed product at that release), with the SDKs its
#          clang.cfg names already wired.
set -eu
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO_ROOT/msc.sh"
d="$(sh "$SHIPYARD_SCRIPTS/fetch_clang22.sh" "$REPO_ROOT/components/clang22")"
for b in clang clang++ ld64.lld ld.lld llvm-ar llvm-ranlib llvm-nm llvm-strip llvm-lipo llvm-install-name-tool llvm-otool llvm-strings; do
  [ -x "$d/bin/$b" ] || { echo "fetch-clang22: $d lacks bin/$b" >&2; exit 1; }
done
for f in lib/libc++.a lib/librecaulk.a; do
  [ -f "$d/$f" ] || { echo "fetch-clang22: $d lacks $f" >&2; exit 1; }
done
echo "$d"
