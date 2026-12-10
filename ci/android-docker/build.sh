#!/usr/bin/env bash
# Builds a debug arm64 APK inside Docker (ci/android-docker/Dockerfile).
#
#   ci/android-docker/build.sh                 dev.twilitrealm.dusk.test — the id of the copy on the handheld
#   APP_ID=dev.twilitrealm.dusk ci/android-docker/build.sh   real app id (a separate install)
#
# Updating in place only works if the installed app was signed with the same key
# (.debug-keystore/ below); otherwise Android refuses with INSTALL_FAILED_UPDATE_INCOMPATIBLE.
# The official igawa6 release APKs (dev.twilitrealm.dusk) use a key we do not have.
#
# Must run from a full clone: the source is tar-piped in including .git (the version
# string comes from `git describe`), and a git worktree's .git is only a pointer file.
#
# Sources are tar-piped in rather than bind-mounted (works with remote/virtiofs Docker
# daemons). The CMake build dir, cargo registry and Gradle cache live in named volumes,
# so a rebuild after a small change is incremental. Output: dist/dusklight-debug.apk
#
# The debug signing key is kept in .debug-keystore/ (git-ignored) and reused, so each
# build installs over the last with `adb install -r`. Without it every fresh container
# generated a new key and the install failed with INSTALL_FAILED_UPDATE_INCOMPATIBLE.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
IMAGE=dusklight-android-build:ndk29
CONTAINER=dusklight-android-build-$$
APP_ID="${APP_ID:-dev.twilitrealm.dusk.test}"
JOBS="${JOBS:-6}"
PRESET=android-arm64
KEYSTORE_DIR="${REPO}/.debug-keystore"

if [[ ! -d "${REPO}/.git" ]]; then
    printf 'error: %s is not a full clone (.git is not a directory; a worktree?).\n' "${REPO}" >&2
    printf 'Build from the main checkout, or a "git clone --no-local" of it. See CLAUDE.md.\n' >&2
    exit 1
fi

mkdir -p "${REPO}/dist"
rm -f "${REPO}/dist/dusklight-debug.apk"

docker build --platform linux/amd64 -t "${IMAGE}" "${REPO}/ci/android-docker"

trap 'docker rm -f "${CONTAINER}" >/dev/null 2>&1 || true' EXIT

docker create --platform linux/amd64 --name "${CONTAINER}" \
    --mount type=volume,source=dusklight-cmake-build,target=/src/build \
    --mount type=volume,source=dusklight-cargo-registry,target=/opt/cargo/registry \
    --mount type=volume,source=dusklight-gradle,target=/root/.gradle \
    -e CMAKE_BUILD_PARALLEL_LEVEL="${JOBS}" \
    -e CARGO_BUILD_JOBS="${JOBS}" \
    "${IMAGE}" \
    bash -euo pipefail -c "
        git config --global --add safe.directory '*'
        # worktree.useRelativePaths sets this extension, which the image's git (2.43)
        # refuses to open. Only the container's copy is edited; worktrees are not shipped.
        git config -f .git/config --unset extensions.relativeworktrees || true
        # The copy has new inodes/ctimes; refresh so the version is not '-dirty'.
        git update-index -q --refresh || true
        git submodule foreach --quiet --recursive 'git update-index -q --refresh || true'
        cmake --preset ${PRESET}
        cmake --build --preset ${PRESET} --target dusklight dusklight_mods
        cd platforms/android
        ./gradlew --no-daemon :app:assembleDebug -PduskApplicationId=${APP_ID}
    " >/dev/null

tar -C "${REPO}" --exclude=./build --exclude=./dist --exclude=./worktrees --exclude=./platforms/android/app/build \
    --exclude=./platforms/android/.gradle --exclude=./.debug-keystore -cf - . | docker cp - "${CONTAINER}:/src"

if [[ -f "${KEYSTORE_DIR}/debug.keystore" ]]; then
    docker cp "${KEYSTORE_DIR}/." "${CONTAINER}:/root/.android"
fi

docker start --attach "${CONTAINER}"

if [[ ! -f "${KEYSTORE_DIR}/debug.keystore" ]]; then
    mkdir -p "${KEYSTORE_DIR}"
    docker cp "${CONTAINER}:/root/.android/debug.keystore" "${KEYSTORE_DIR}/debug.keystore"
    printf 'Saved new debug signing key to %s\n' "${KEYSTORE_DIR}/debug.keystore"
fi

docker cp "${CONTAINER}:/src/platforms/android/app/build/outputs/apk/debug/app-arm64-v8a-debug.apk" \
    "${REPO}/dist/dusklight-debug.apk"
printf 'APK (%s): %s\n' "${APP_ID}" "${REPO}/dist/dusklight-debug.apk"
