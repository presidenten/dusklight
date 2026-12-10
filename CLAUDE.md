# Dusklight dual-screen fork — agent notes

Android dual-screen fork of Dusklight (reimplementation of Twilight Princess). The second
screen shows a companion HUD/map/items panel; target devices are dual-screen handhelds
(AYN Thor; the user plays on an Odin 2 Portal), plus TVs via the WiFiHDMI app (an untrusted
VirtualDisplay).

- Architecture, the upstream-file touchpoint table and smoke tests: `docs/dualscreen-fork.md`
- Desktop build prerequisites: `docs/building.md`

## Repos and branches

| Remote | Repo | Role |
|--------|------|------|
| `origin` | presidenten/dusklight | this fork — push here |
| `igawa6` | igawa6/dusklight | the fork we forked from (`dual-screen-v2`) |
| `upstream` | TwilitRealm/dusklight | original Dusklight (`main`, tags `vX.Y.Z`) |

- `dual-screen-v2` is the main branch. Never commit to it directly — work on a branch.
- Current work: `fix/swap-screens` (pushed) — Swap Screens for WiFiHDMI, upstream main
  post-v2.0.3, the Docker build. Confirmed working on the device 2026-12-10. **No PR into
  `dual-screen-v2` until the user goes live with WiFiHDMI** — don't open one unasked.
- Commit with the configured identity (`3883897+presidenten@users.noreply.github.com`).
  Never pass `-c user.email=...`: GitHub rejects pushes carrying the private address
  (GH007), and fixing it means rewriting history — including the aurora commit, whose new
  hash ripples into every superproject commit.
- The user does the pushes. Push the aurora branch first, then the fork, then verify with
  a fresh `git clone` + `git submodule update --init extern/aurora` from GitHub.
- `extern/aurora` points at **presidenten/aurora**, branch `aux-window-dualscreen`
  (forked from igawa6/aurora's branch of the same name). In the submodule, `origin` is our
  fork, `igawa6` the one we forked from, `upstream` encounter/aurora. Push the Aurora
  branch **before** the superproject commit that points at it, or other clones fail with
  "not our ref".
- `/workspace/dusklight` (if present) is a scratch clone of igawa6/dusklight where the
  WiFiHDMI Swap Screens fix was first developed. Its changes were curated into this fork;
  the pieces missing here were left out on purpose. This repo is the source of truth.

## Building the Android APK

```bash
ci/android-docker/build.sh                              # dev.twilitrealm.dusk.test (default)
APP_ID=dev.twilitrealm.dusk ci/android-docker/build.sh  # real app id — a separate install
JOBS=6 ...                                              # parallelism (default 6)
```

The user's handheld runs **`dev.twilitrealm.dusk.test`** signed with `.debug-keystore/`, so the
default build installs as an upgrade and keeps their saves. The official igawa6 release
APKs (`dev.twilitrealm.dusk`, cert `CN=Dusklight Local Build`) use a key we don't have — no
build of ours can upgrade those, release or debug.

- Output: `dist/dusklight-debug.apk` (git-ignored). Move the previous APK aside first if it
  should be kept — the script deletes it.
- Runs in Docker image `dusklight-android-build:ndk29` (NDK 29, built from
  `ci/android-docker/Dockerfile`). Caches live in named volumes `dusklight-cmake-build`,
  `dusklight-cargo-registry`, `dusklight-gradle`, so rebuilds are incremental. A full
  rebuild (e.g. after a compiler-flag change) is ~2.7k steps, ~15 min; the image is amd64
  and runs emulated on an arm64 host.
- Must run from a **full clone**, not a git worktree (the repo is tar-piped in with `.git`
  for `git describe`). `./worktrees` is left out of the tarball, and the
  `extensions.relativeworktrees` flag (set by the global `worktree.useRelativePaths`) is
  stripped from the container's copy because the image's git 2.43 refuses it. To build another branch without touching the main checkout:
  ```bash
  S=<scratch>/src
  git clone --no-local /workspace/dusklight-fork "$S" && cd "$S"
  git checkout <branch>
  for m in extern/aurora extern/borealis mods/randomizer mods/cosmetics; do
    git config submodule.$m.url /workspace/dusklight-fork/$m; done
  git -c protocol.file.allow=always submodule update --init --recursive
  cp -r /workspace/dusklight-fork/.debug-keystore "$S"/
  ci/android-docker/build.sh   # then copy $S/dist/dusklight-debug.apk back to dist/
  ```
- Signing: `.debug-keystore/` (git-ignored, never commit). Reused so `adb install -r`
  updates the previous build. Updating an install signed with another key fails with
  `INSTALL_FAILED_UPDATE_INCOMPATIBLE`; uninstalling to get past it deletes the saves.
- Check what was built (package id and version):
  ```bash
  docker run --rm -i --platform linux/amd64 dusklight-android-build:ndk29 \
    sh -c 'cat > /a.apk; /opt/android-sdk/build-tools/36.1.0/aapt2 dump badging /a.apk | head -1' \
    < dist/dusklight-debug.apk
  ```
  The script's closing `APK (<id>)` line only echoes `APP_ID`; trust `aapt2`.
- Logging: Android defaults to Error level (`src/dusk/logging.cpp`); Debug floods logcat.

## On the device

`adb` is not available in the dev container — give the user commands to run on their Mac
(the repo is at `~/kod/prime/workspace/references/dusklight-fork` there):

```bash
adb shell pm list packages | grep -i dusk                 # expect dev.twilitrealm.dusk.test
adb install -r ~/kod/prime/workspace/references/dusklight-fork/dist/dusklight-debug.apk
adb shell am start -n dev.twilitrealm.dusk.test/dev.twilitrealm.dusk.DuskActivity \
  --es borealis_args "--log-level debug"                  # full logging for a bug hunt
```

To compare signing keys, have the user `adb pull` the installed APK (path from
`adb shell pm path <pkg>`) into `dist/` and run `apksigner verify --print-certs` in the
build image. Never suggest uninstalling to get past a key mismatch — it deletes the saves.

## Dev container limits

- A Linux desktop build is not possible in the dev container: no root (`sudo` is blocked
  by no-new-privileges), so the X11/Vulkan/ALSA dev packages cannot be installed. Use the
  Docker build to check that code compiles.

## Syncing with upstream

Merge, never rebase: `dual-screen-v2` is published and the history already uses merges
("Merge Dusklight v2.0.3 into dual-screen-v2").

1. `scripts/sync-upstream.sh` — fetches `upstream`, reports how far behind we are and
   whether upstream moved `extern/aurora`. It does not merge without `--merge`, and its
   `--merge` build step needs the desktop toolchain, so merge by hand here.
2. In a branch: `git merge --no-ff upstream/main`. Conflicts land in the files listed in
   `docs/dualscreen-fork.md`.
3. If upstream moved `extern/aurora`: on `aux-window-dualscreen` in `extern/aurora`,
   `git fetch upstream` and **merge** upstream's new SHA (no rebase, no force-push — the
   branch is published). Record it with `git add extern/aurora`; if a conflict blocks
   that, read the hash with `git -C extern/aurora rev-parse HEAD` and use
   `git update-index --cacheinfo 160000,<hash>,extern/aurora` — never type a hash by hand.
   Push order: `git -C extern/aurora push origin aux-window-dualscreen`, then the fork.
4. `src/dusk/settings.h`: fork ConfigVars must stay at the **end** of their struct.
   Mods are compiled against upstream headers; a fork field mid-struct shifts every later
   offset. Upstream's own new fields go where upstream put them.
5. Build the APK (above) before calling the merge done.

## Gotchas

- The shell is zsh: `"$c:$f"` applies zsh modifiers to `$c` — write `"${c}:${f}"`.
- `git apply` is all-or-nothing: if any file fails, nothing is applied. Read all the
  output, not only `tail`.
- Untracked local tooling is hidden via `.git/info/exclude` (`/dist/`, `/.debug-keystore/`).
  Check it before assuming a file is absent or tracked.
- This checkout began as a shallow single-branch clone; it is unshallowed and `origin`
  now fetches all branches. If history looks truncated (5 commits), run
  `git fetch --unshallow origin`.
- Android behaviour (dual screen, Swap Screens, WiFiHDMI TV) can only be verified on the
  device: build, hand the APK over, and list what to check.
