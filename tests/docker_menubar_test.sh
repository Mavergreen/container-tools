#!/bin/sh
# platform: host-agnostic
# Consistency: the menu-bar app is an LSUIElement, and the pkg installs + launches it.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
fail() { echo "docker_menubar_test: FAIL: $*" >&2; exit 1; }

grep -q 'LSUIElement' "$ROOT/menubar/Info.plist.in" || fail "app must be LSUIElement (agent)"
grep -q 'dev.mavergreen.DockerMenu' "$ROOT/menubar/CMakeLists.txt" || fail "bundle id missing"

# App icon derives from the project's shipping-container art (NOT a whale — see
# updater/ICON-CREDIT.txt), single-sourced from updater/ where the .icns is generated.
[ -f "$ROOT/updater/container-tools-updater.icns" ] || fail "container art .icns missing"
grep -q 'CFBundleIconFile' "$ROOT/menubar/Info.plist.in" || fail "Info.plist must declare CFBundleIconFile"
grep -q 'MACOSX_BUNDLE_ICON_FILE' "$ROOT/menubar/CMakeLists.txt" || fail "CMake must set MACOSX_BUNDLE_ICON_FILE"
grep -q 'container-tools-updater.icns' "$ROOT/menubar/CMakeLists.txt" || fail "menubar must bundle the container art .icns"

# Menu-bar glyph derives from the container art, NOT a whale (updater/ICON-CREDIT.txt),
# is a template image (inverts on light/dark menu bars), and encodes four VM states.
AD="$ROOT/menubar/AppDelegate.m"
if grep -qi 'whale' "$AD"; then fail "menu-bar glyph must not be a whale (see updater/ICON-CREDIT.txt)"; fi
if grep -qi 'docker mark' "$AD"; then fail "menu-bar glyph must not imitate the Docker mark"; fi
grep -qi 'container' "$AD" || fail "menu-bar glyph must draw a container"
grep -q 'template = YES' "$AD" || fail "menu-bar glyph must be a template image"
grep -q '"no-fusion"' "$AD" || fail "glyph must distinguish needs-attention states (no-fusion/absent/error)"
# VMware pauses the VM when the Mac's disk fills (ctl's host-disk-full): the menu must say so and
# flag attention, not offer Start Docker for a VM that is paused, not stopped.
[ "$(grep -c '"host-disk-full"' "$AD")" -ge 3 ] \
  || fail "menu must title, flag and special-case the host-disk-full state"

# On-demand "Check for Updates" hands off to the bundled Sparkle updater with --user
# (interactive check) — the same executable the daily LaunchAgent runs with --background.
grep -q 'Check for Updates' "$AD" || fail "menu must offer 'Check for Updates'"
# Must launch the updater via LaunchServices (open), NOT fork+exec on the executable: Sparkle's
# package-install needs a LaunchServices-launched host, or AuthorizationExecuteWithPrivileges fails
# (-60008). See the updater's Info.plist.in comment in shipyard.
grep -q '/usr/bin/open' "$AD" || fail "'Check for Updates' must launch the updater via open (LaunchServices), not fork+exec"
grep -q 'container-tools-updater.app' "$AD" || fail "'Check for Updates' must open the bundled updater .app"
if grep -q 'container-tools-updater.app/Contents/MacOS/container-tools-updater' "$AD"; then
  fail "'Check for Updates' must NOT fork+exec the updater executable directly (breaks Sparkle install)"
fi
grep -q '"--user"' "$AD" || fail "'Check for Updates' must run the updater with --user (interactive)"

# When the VM is on an older boot2docker.iso than the freshly-installed one, the menu (a reliable GUI
# session) surfaces a roll-onto-new-image action. This replaced the updater's post-install modal
# dialog, which silently failed to appear from its relaunched process (dogfooding 2026-07-31).
# Detection via the `image-status` verb; the action drives `image-upgrade`; both are docker-machine-ctl
# verbs, so the identical roll runs headless from the CLI (`docker-machine-ctl image-upgrade`).
grep -q 'Update VM Image' "$AD" || fail "menu must offer 'Update VM Image' when the VM image is stale"
grep -q 'overview.image' "$AD" || fail "menu must detect a stale VM image from the overview's image line"
grep -q 'image-upgrade'   "$AD" || fail "'Update VM Image' must drive the image-upgrade verb"

# A menu-bar extra (LSUIElement) has no app menu; binding Cmd-Q to Quit is not sensible.
if grep -q 'keyEquivalent:@"q"' "$AD"; then fail "Quit must carry no shortcut (no Cmd-Q on a menu-bar extra)"; fi

grep -q -- '--menubar-app' "$ROOT/cmake/package_pkg.sh" || fail "package_pkg.sh needs --menubar-app"
grep -q 'Applications/Mavericks Container Tools.app' "$ROOT/cmake/package_pkg.sh" \
  || fail "package_pkg.sh must install the app to /Applications"
grep -q -- '--postinstall-hook' "$ROOT/cmake/package_pkg.sh" || fail "package_pkg.sh must wire in the postinstall hook"
grep -q 'asuser' "$ROOT/cmake/postinstall-hook.sh" || fail "the postinstall hook must launch the app as the console user"

grep -q -- '--menubar-app' "$ROOT/.github/workflows/release.yml" || fail "release.yml must pass --menubar-app"
# The menu-bar app (and the updater) build through cmake/build_apps.sh with clang22, on the Linux
# build-apps job: shipyard-cmake on a Mac, the host's cmake on Linux (where shipyard's
# MavericksShipyard_DIR points find_package at the action checkout).
grep -qE '^[[:space:]]*run: sh cmake/build_apps\.sh ' "$ROOT/.github/workflows/release.yml" \
  || fail "release.yml must build the apps with cmake/build_apps.sh"
grep -q -- '-S "$ROOT/$app"' "$ROOT/cmake/build_apps.sh" || fail "build_apps.sh must configure each app's own project"
grep -q 'fetch-clang22.sh' "$ROOT/cmake/build_apps.sh" || fail "build_apps.sh must compile with clang22"

# Fusion-absent is actionable: a "Get VMware Fusion" item/handler runs the get-fusion helper, and a
# one-time alert (seeded in NSUserDefaults) prompts on first no-fusion. The old dead disabled item is gone.
grep -q 'doGetFusion' "$AD" || fail "menu must have a doGetFusion action for the no-fusion state"
grep -q '@selector(doGetFusion:)' "$AD" || fail "the Get-VMware-Fusion menu item must wire @selector(doGetFusion:)"
grep -q 'container-tools-get-fusion' "$AD" || fail "doGetFusion must run the get-fusion helper"
grep -q 'MDFusionPromptSeeded' "$AD" || fail "must guard the one-time Fusion alert via NSUserDefaults"
grep -q 'NSAlert' "$AD" || fail "must show an NSAlert when Fusion is absent"
grep -q '@"Get VMware Fusion' "$AD" || fail "menu/alert must offer 'Get VMware Fusion'"

# The VM's disk: a line in the menu from the overview's disk line (asked off the main thread, so
# opening the menu never waits on the VM), the attention badge when it is low, and
# a "Free Up Space…" action that confirms with `reclaimable` and then runs `free-space`. The disk
# filled silently once (2026-09-24); these are what make that visible and fixable from the menu.
MC="$ROOT/menubar/MDController.m"
grep -q 'overview.disk' "$AD" || fail "the disk line must come from the overview"
grep -q '@"Disk: ' "$AD" || fail "the menu must show a 'Disk: …' line"
grep -q '@"Disk almost full: ' "$AD" || fail "a low disk must read 'Disk almost full: …'"
grep -q 'diskLow' "$AD" || fail "a low disk must raise the icon's attention badge"
grep -q '@"Free Up Space…"' "$ROOT/menubar/MDMainMenu.m" || fail "the Docker menu must offer 'Free Up Space…'"
grep -q 'runVerb:@"reclaimable"' "$AD" || fail "Free Up Space must confirm with what the reclaimable verb reports"
grep -q 'runAndRefresh:@"free-space"' "$AD" || fail "Free Up Space must drive the free-space verb"
grep -q 'not touched' "$AD" || fail "the Free Up Space confirmation must say containers and volumes are not touched"

# Self-sizing (2026-11-24): one checkmark item drives `docker-machine-ctl autosize on|off`, its state
# from the overview's `autosize` line; a held resize shows as a passive line.
grep -q '"Size automatically"' "$ROOT/menubar/MDPreferences.m" || fail "Preferences must offer 'Size automatically'"
grep -q '@"autosize", (on ? @"off" : @"on")' "$AD" || fail "'Size Automatically' must run ctl autosize on|off"
grep -q 'isEqualToString:@"autosize"' "$ROOT/menubar/MDOverview.m" || fail "the overview must parse the autosize line"
grep -q 'isEqualToString:@"autosize-pending"' "$ROOT/menubar/MDOverview.m" || fail "the overview must parse autosize-pending"
grep -q 'when idle' "$AD" || fail "a held resize shows as 'Resizes to … when idle'"

# Live state (2026-11-23): the shell posts a Darwin notification on every change and the app asks
# overview-status, off the main thread, one at a time. No cache files, no rules of the app's own.
M="$ROOT/menubar"
grep -q 'dev.mavergreen.container-tools.changed' "$M/MDWatchers.m" || fail "the app must listen for the shell's change notification"
grep -q 'notify_register_dispatch' "$M/MDWatchers.m" || fail "listen with notify_register_dispatch"
grep -q 'overview-status' "$M/MDController.m" || fail "the app must ask overview-status"
grep -q 'stringWithContentsOfFile' "$M/MDController.m" && fail "the app must not read cache files"
grep -q 'vmxPid\]' "$AD" && fail "no synchronous vmx-pid lookup on the refresh path"
grep -q 'shownState' "$AD" && fail "the app adds no state rules of its own (overview-status folds readiness in)"
grep -q 'Checking Docker' "$AD" || fail "before the first overview the menu says Checking Docker…"
grep -q 'MDOverview.m' "$M/CMakeLists.txt" || fail "MDOverview.m must be built"
grep -q 'iconForState:@"working:"' "$AD" || fail "a menu action's instant icon must read as in progress (working:)"
grep -q 'lastFull = nil' "$AD" || fail "after Free Up Space / Enlarge VM Disk, the next overview must be --full (fresh disk numbers)"
grep -q 'kFetchTimeout' "$M/MDController.m" || fail "a hung overview-status must not freeze the menu: the app bounds each fetch"
grep -q 'removeAllItems' "$AD" || fail "an open menu updates in place (rebuild into the same NSMenu)"
grep -q 'then start Docker' "$AD" || fail "a start refused for room offers Start once space is freed"
grep -q 'parseFailed' "$AD" || fail "an overview that doesn't parse must not keep the 2 s cadence forever"
grep -q 'applyOverview' "$M/MDWatchers.m" && fail "stale comment: MDWatchers names applyOverview:"
# The app runs from the standalone archive too, as <tree>/<Name>.app beside <tree>/bin: it finds its
# tools beside itself first, and the .pkg's install location only as the fallback, named once.
MC="$ROOT/menubar/MDController.m"
grep -q 'NSString \*MDToolPath(NSString \*name)' "$MC" || fail "MDController must define MDToolPath(name)"
grep -q 'stringByDeletingLastPathComponent' "$MC" || fail "MDToolPath must look beside the app bundle first"
[ "$(cat "$ROOT"/menubar/*.m | grep -c '/usr/local/mavergreen')" = 1 ] || fail "the install prefix must appear once, as MDToolPath's fallback"
grep -q 'MDToolPath(@"docker-machine-ctl")' "$MC" || fail "ctl must be found through MDToolPath"
grep -q 'MDToolPath(@"container-tools-get-fusion")' "$ROOT/menubar/AppDelegate.m" || fail "get-fusion must be found through MDToolPath"
echo "docker_menubar_test: live-state OK"

# The window (2026-12-07): a simplified Docker Desktop, shaped as a Mavericks app. The status menu
# keeps Docker's state and its start/stop; the window, its menu bar and Preferences have the rest.
# The panes render ctl's container verbs; while a window is open the app is in the Dock.
for f in MDMainWindow.m MDContainersPane.m MDPreferences.m MDMainMenu.m MDContainers.m; do
  grep -q "$f" "$M/CMakeLists.txt" || fail "$f must be built"
done
for gone in MDSettingsPane MDTroubleshootPane; do
  grep -q "$gone" "$M/CMakeLists.txt" && fail "$gone is gone: Preferences, the menus and the drawer replace it"
done
# One app identity everywhere it shows: "Mavericks Container Tools" (mavergreen-conventions, Product naming).
grep -q 'MACOSX_BUNDLE_BUNDLE_NAME "Mavericks Container Tools"' "$M/CMakeLists.txt" || fail "CFBundleName is the app identity"
grep -q '@"Open Mavericks Container Tools"' "$AD" || fail "the status menu opens the window (no ellipsis: no dialog follows)"
grep -q '@"Quit Mavericks Container Tools"' "$AD" || fail "the status menu's Quit names the app"
grep -q 'win.title = @"Mavericks Container Tools"' "$M/MDMainWindow.m" || fail "the window is titled with the app's name"
grep -q 'NSString \*name = @"Mavericks Container Tools"' "$M/MDMainMenu.m" || fail "About, Hide and Quit name the app"
grep -rq 'Container Tools for Mavericks' "$M" && fail "'Container Tools for Mavericks' is the prose name, not the app's"
# The status menu holds still: Start and Stop are both always there, the one that doesn't apply dimmed.
grep -q 'validateMenuItem' "$AD" || fail "Docker commands are dimmed, not hidden, when they don't apply"
grep -q 'applicationDockMenu' "$AD" || fail "the Dock icon's menu starts and stops Docker"
grep -q 'applicationShouldHandleReopen' "$AD" || fail "opening the app again shows the window"
grep -q 'didActivateNotification' "$AD" || fail "clicking a notification opens the window"
grep -q 'NSApplicationActivationPolicyRegular' "$AD" || fail "an open window puts the app in the Dock"
grep -q 'NSApplicationActivationPolicyAccessory' "$AD" || fail "closing the last window takes it out again"
# Every window command is in the menu bar (Container and Docker menus), with a toolbar and a
# contextual menu on the same commands.
for item in '"Container"' '"Docker"' '@"Preferences…"' '@"Show Diagnostics"' '@"Customize Toolbar…"' '@"Bring All to Front"'; do
  grep -q "$item" "$M/MDMainMenu.m" || fail "the menu bar must have $item"
done
grep -q 'commandItems' "$M/MDMainMenu.m" || fail "the Container menu lists the pane's commands"
grep -q 't.menu = ctx' "$M/MDContainersPane.m" || fail "container rows have a contextual menu"
grep -q 'NSToolbar' "$M/MDMainWindow.m" || fail "the window's commands are on a toolbar"
grep -q 'NSDrawer' "$M/MDMainWindow.m" || fail "diagnostics are in the window's drawer"
grep -q 'sortDescriptorPrototype' "$M/MDContainersPane.m" || fail "the container table sorts by column"
grep -q 'NSTableViewSelectionHighlightStyleSourceList' "$M/MDContainersPane.m" || fail "projects are in a source list"
grep -q 'runVerb:@"containers"' "$M/MDContainersPane.m" || fail "the window lists with ctl containers"
grep -q '@\[@"container", action, c.cid\]' "$M/MDContainersPane.m" || fail "container actions go through ctl container"
grep -q 'container-logs' "$M/MDContainersPane.m" || fail "logs come from ctl container-logs"
grep -q 'container-shell' "$M/MDContainersPane.m" || fail "Terminal runs ctl container-shell"
# The shell opens in the user's default terminal (the shell-role handler for executables, which iTerm's
# "Make Default Term" sets), named in the menus. A .command file would always go to Terminal.
grep -q 'LSCopyDefaultRoleHandlerForContentType(CFSTR("public.unix-executable"), kLSRolesShell)' "$M/MDContainersPane.m" \
  || fail "the shell must open in the default terminal"
grep -q 'withApplication:MDTerminalPath()' "$M/MDContainersPane.m" || fail "the shell opens with the default terminal"
grep -q '\.command"' "$M/MDContainersPane.m" && fail "a .command file ignores the default terminal"
grep -q '@"Open in " stringByAppendingString:MDTerminalName()' "$M/MDContainersPane.m" || fail "the menu names the default terminal"
grep -q 'Its volumes are kept' "$M/MDContainersPane.m" || fail "Remove confirms first and says volumes are kept"
grep -q 'cancel.keyEquivalent = @"\\r"' "$M/MDContainersPane.m" || fail "Return cancels a Remove: it loses data"
grep -q 'isEqualToString:@"version 1"' "$M/MDContainers.m" || fail "the container list must check its version line"
grep -q 'run again with --restart' "$M/MDPreferences.m" || fail "a size that needs a restart is confirmed before restarting"
grep -q 'runVerb:@"diagnostics"' "$M/MDMainWindow.m" || fail "the drawer shows ctl diagnostics"
for gone in '@"Show Log"' '@"Show Diagnostics…"' '@"Enlarge VM Disk…"' '@"Start Docker at Login"' 'Troubleshoot'; do
  grep -q "$gone" "$AD" && fail "the status menu no longer has $gone"
done
# Review findings (2026-12-07), each a way the window misled or stranded someone.
grep -q 'shouldPresentNotification' "$AD" || fail "a failure banner must show while a window of ours is in front"
grep -q 'w.isMiniaturized' "$AD" || fail "a minimized window still keeps the app in the Dock"
grep -q 'finishing-setup can last' "$AD" || fail "Stop and Repair stay available while setup won't finish"
grep -q 'toolbar validateVisibleItems' "$M/MDContainersPane.m" || fail "the toolbar follows a refresh, not only clicks"
grep -q 'mkdtemp' "$M/MDContainersPane.m" || fail "the shell script is kept out of the folders the VM shares"
grep -q 'keyCode == 53' "$M/MDContainersPane.m" || fail "Escape still cancels a Remove"
grep -q 'NSISOLatin1StringEncoding' "$M/MDController.m" || fail "output that isn't UTF-8 must still show"
# Nothing newer than 10.9 (the SDK has none of it; the runtime would crash): a few likely slips.
grep -nE 'secondaryLabelColor|NSVisualEffectView|NSStackView|labelColor\]|NSGridView' "$M"/*.m && fail "an API newer than 10.9"
echo "docker_menubar_test: OK"
