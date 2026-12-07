# Build ingredients

Everything baked into the shipped `.pkg`, and how a change to it reaches a release. An *ingredient* is
an input to the product; the *own upstream* is the thing a repo exists to port.

**This repo is its own upstream.** It assembles several independent docker components around its own
code (`cmake/`, `menubar/`, `payload/`, the updater), so it versions itself by date, `YYYYMMDD.N`, with
no `-mavericks.N` axis (see `## Versioning`). The date is the UTC day this repo's own code last changed,
derived by shipyard's `release-version.sh`; `UPSTREAM_VERSION` is only what a dev build with no `VERSION`
falls back to:

- A release carrying any change besides ingredient pins ships as `<date>.1`, that change's day.
- An ingredient-only repackage keeps the last tag's date and ships as `<date>.(N+1)`. The repackage caller runs
  with `own-upstream-paths: ""`, so every pin under `components/` is an ingredient.

Releases through `20260727-mavericks.37` used the port scheme. Sparkle orders `20261018.1` after them.

| Ingredient | Pinned in | Renovate | On a bump |
|---|---|---|---|
| docker CLI | `components/docker-cli/version` (`REPO=` + `REF=` + `DIGEST=`) | ✅ `git-refs` + `currentDigest` | watched path → repackage dispatched → `<date>.(N+1)` |
| docker CLI patch overlay | `components/docker-cli/patches/*.patch` | n/a (this repo's own fix) | **is** an ingredient — it is applied into the built binary, so a change rebuilds it |
| docker Compose | `components/docker-compose/version` | ✅ `git-refs` + `currentDigest` | same |
| docker buildx (the BuildKit plugin `docker build` uses) | `components/docker-buildx/version` | ✅ `git-refs` + `currentDigest` | same |
| docker Compose patch overlay | `components/docker-compose/patches/*.patch` | n/a (this repo's own fix) | **is** an ingredient: applied into compose's vendored modules (0001 lets compose find docker-buildx beside itself, so `docker compose build` uses BuildKit) |
| docker Machine | `components/docker-machine/version` | ✅ `git-refs` + `currentDigest` | same |
| docker Machine patch overlay | `components/docker-machine/patches/*.patch` | n/a (this repo's own fix) | **is** an ingredient: applied into the built binary with shipyard's `apply_patches.sh` (0001 lets `create` survive Fusion 8.5's guest-side shared-folder mount failing on boot2docker's 5.15 kernel; 0004 shares the user's temp folder with the VM at its own path, so binds from `$TMPDIR` work) |
| lazydocker | `components/lazydocker/version` | ✅ `git-refs` + `currentDigest` | same |
| boot2docker source | `components/boot2docker/version` | ✅ `git-refs` + `currentDigest` | same; the iso build re-clones (commit-digest-verified) + rebuilds |
| boot2docker build base (Debian) | `components/boot2docker/version` (`BASE=debian:<N>-slim@sha256:…`) | ✅ `docker` + `currentDigest` (digest refreshes and the next Debian major) | same; replaces upstream's hard-coded `FROM` (`cmake/rebase_dockerfile.sh`), whose bullseye aged out of security support and broke `apt-get update` |
| boot2docker patch overlay | `components/boot2docker/patches/*.patch` | n/a (this repo's own fix) | **is** an ingredient — it is applied into the iso, so a change rebuilds it |
| Mavergreen Go cross toolchain | `components/golang/version` | ✅ `github-releases` on `Mavergreen/golang-126` | watched path → repackage rebuilt on the new Go |
| clang22 (the apps' compiler) | `components/clang22/version` | ✅ `github-releases` on `Mavergreen/clang-22`, verified against that release's `SHA256SUMS` by shipyard's `fetch_clang22.sh` | compiles the Sparkle updater and the menu-bar app on every host (`cmake/build_apps.sh`), and its `llvm-*` tools read the pkg's Mach-Os on Linux; a bump rebuilds both apps and re-cuts via `repackage-on-ingredient-bump` |
| MacOSX10.9 SDK, Sparkle framework | `Mavergreen/shipyard@v1` | ✅ github-actions manager tracks the tag | `@v1` is a *moving* tag: content changes without the pin changing, so nothing auto-repackages |

Not ingredients: `cmake/`, `menubar/`, `payload/`, and the updater are this repo's own code. A change
there moves the derived date to the day of the change, and you cut the release deliberately
(`workflow_dispatch` with `local_release=true`), which ships `<date>.1`.

## Why the patch counts as an ingredient

`cmake/build_boot2docker.sh` applies every `components/boot2docker/patches/*.patch` into the iso build,
and `cmake/build_docker_cli.sh` applies every `components/docker-cli/patches/*.patch` into the docker
CLI build (adding `/usr/local/mavergreen/container-tools/lib/docker/cli-plugins` to its plugin search
list), `cmake/build_docker_compose.sh` applies every `components/docker-compose/patches/*.patch` into
compose's vendored modules (compose finds plugins through its own copy of docker/cli, which the
docker-cli patch never reaches), and `cmake/build_docker_machine.sh` applies every `components/docker-machine/patches/*.patch`
into docker-machine, so each patch overlay changes the shipped product exactly as a version bump would. The caller
watches `components/**`, which covers all four — and generated release notes describe a patch by its
subject line and line delta rather than a meaningless byte count.

## Acceptance is manual for the iso

CI proves the build and the fetch/fingerprint gates; a modern runner cannot boot-proof the iso, so the
boot-proof auto-skips (`ctest` code 77). Real-10.9 boot testing is the acceptance bar — do not read a
green CI as proof the iso boots.

## Acceptance on real 10.9

Every release is installed on a real 10.9.5 guest before it publishes: release.yml's `on-mavericks`
job (`Mavergreen/mavericks-vm`) installs the pkg the way a user does, runs `tests/smoke-mavericks.sh`
there, and runs the repo's tests under 10.9's own `/bin/sh` and tools. What the guest cannot run is
declared below as `on-target:` deviations and stays manual acceptance on a real Mac.

## Upstream release notes

No upstream release notes: there is no single upstream to link. The product bundles eight components
(docker-cli, docker-compose, docker-buildx, docker-machine, lazydocker, boot2docker, golang, clang22), each an ingredient
with its own pin; their changes are named in each release's generated "Build ingredients" section.

## Versioning

- self-upstream-date

## Trust

- trust: deviates: trust behaviour untested in this product; awaits the shipyard harness (shipyard QUEUE 219 part 3)

## Conformance deviations

- scheme: Container Tools is its own upstream (its own code around bundled ingredients, no single release of someone else's to repackage), so it versions itself by date as YYYYMMDD.N with no -mavericks.N axis
- unlinked:components/boot2docker/version:BASE: a Debian slim base-image refresh publishes no change notes
- unlinked:components/*/patches/*: our own patches, each described by its Subject line and in the table above
- on-target:docker-vm: VMware Fusion does not run nested in the QEMU guest, so the Docker VM itself, and everything that needs its daemon (docked, docker run, VM create/start/stop), is accepted by hand on a real Mac
- on-target:menubar-gui: the guest has no screen, so the menu bar app's and the updater's GUI are accepted by hand on a real Mac; the smoke checks only that both are installed
