#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: scripts/publish-release.sh [options]

Build a release-signed arm64-v8a Android APK for Traffix with a monotonic
versionCode and publish it to GitHub Releases (Obtainium-ready).

Options:
  --build-only           Build and verify the APK locally without uploading
  --dry-run              Print planned actions without building or uploading
  --apk <path>           Upload an existing APK instead of building (requires --tag)
  --tag <tag>            Release tag (e.g. v2.0.202612260610; required with --apk)
  --base-version <X.Y>   Override base version read from export_presets.cfg
  --repo <owner/repo>    GitHub repository (default: AndreyKarmanov/traffix)
  --target <branch>      Target branch/commit for the release tag (default: main)
  --notes <text>         Release notes body
  -h, --help             Show this help message

Environment:
  TRAFFIX_SIGNING_ENV    Path to signing env file (default: .secrets/signing.env,
                         falling back to ~/.config/traffix/signing.env)
  GH_BIN                 Path to gh CLI binary override
EOF
}

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
PRESETS_FILE="$REPO_ROOT/export_presets.cfg"
if [[ -n "${TRAFFIX_SIGNING_ENV:-}" ]]; then
    SIGNING_ENV="$TRAFFIX_SIGNING_ENV"
elif [[ -f "$REPO_ROOT/.secrets/signing.env" ]]; then
    SIGNING_ENV="$REPO_ROOT/.secrets/signing.env"
else
    SIGNING_ENV="$HOME/.config/traffix/signing.env"
fi

BUILD_ONLY=false
DRY_RUN=false
APK_OVERRIDE=""
TAG_OVERRIDE=""
BASE_VERSION_OVERRIDE=""
REPO="AndreyKarmanov/traffix"
TARGET="main"
NOTES=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --build-only)
            BUILD_ONLY=true
            shift
            ;;
        --dry-run)
            DRY_RUN=true
            shift
            ;;
        --apk)
            [[ $# -ge 2 ]] || { echo "error: --apk requires a path" >&2; exit 2; }
            APK_OVERRIDE="$2"
            shift 2
            ;;
        --tag)
            [[ $# -ge 2 ]] || { echo "error: --tag requires a value" >&2; exit 2; }
            TAG_OVERRIDE="$2"
            shift 2
            ;;
        --base-version)
            [[ $# -ge 2 ]] || { echo "error: --base-version requires a value" >&2; exit 2; }
            BASE_VERSION_OVERRIDE="$2"
            shift 2
            ;;
        --repo)
            [[ $# -ge 2 ]] || { echo "error: --repo requires owner/repo" >&2; exit 2; }
            REPO="$2"
            shift 2
            ;;
        --target)
            [[ $# -ge 2 ]] || { echo "error: --target requires a branch or commit" >&2; exit 2; }
            TARGET="$2"
            shift 2
            ;;
        --notes)
            [[ $# -ge 2 ]] || { echo "error: --notes requires text" >&2; exit 2; }
            NOTES="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "error: unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

if [[ -n "$APK_OVERRIDE" && -z "$TAG_OVERRIDE" ]]; then
    echo "error: --apk requires --tag" >&2
    exit 2
fi

if [[ -n "$APK_OVERRIDE" && "$BUILD_ONLY" == "true" ]]; then
    echo "error: --apk and --build-only cannot be combined" >&2
    exit 2
fi

find_apksigner() {
    if command -v apksigner >/dev/null 2>&1; then
        command -v apksigner
        return 0
    fi
    local latest=""
    if [[ -d /opt/android-sdk/build-tools ]]; then
        latest="$(find /opt/android-sdk/build-tools -mindepth 2 -maxdepth 2 -name apksigner -type f 2>/dev/null | sort -V | tail -n1 || true)"
    fi
    if [[ -n "$latest" && -x "$latest" ]]; then
        printf '%s\n' "$latest"
        return 0
    fi
    return 1
}

find_gh() {
    local plugin_gh="/home/andrey/.gemini/config/plugins/github/skills/github/scripts/gh"
    if [[ -n "${GH_BIN:-}" ]]; then
        printf '%s\n' "$GH_BIN"
        return 0
    fi
    if [[ -x "$plugin_gh" ]]; then
        printf '%s\n' "$plugin_gh"
        return 0
    fi
    if command -v gh >/dev/null 2>&1; then
        command -v gh
        return 0
    fi
    return 1
}

verify_apk() {
    local apk="$1"
    [[ -f "$apk" ]] || { echo "error: APK not found at $apk" >&2; exit 1; }

    local apksigner_bin
    apksigner_bin="$(find_apksigner)" || { echo "error: apksigner not found in PATH or /opt/android-sdk/build-tools" >&2; exit 1; }

    local verify_out
    verify_out="$("$apksigner_bin" verify --print-certs "$apk" 2>&1)" || {
        echo "error: apksigner verification failed for $apk" >&2
        echo "$verify_out" >&2
        exit 1
    }

    if grep -q "Android Debug" <<<"$verify_out"; then
        echo "error: APK is signed with the Android Debug keystore, not the release keystore!" >&2
        echo "$verify_out" >&2
        exit 1
    fi

    echo "Signature verified:"
    echo "$verify_out"
}

if [[ -n "$BASE_VERSION_OVERRIDE" ]]; then
    BASE_VERSION="$BASE_VERSION_OVERRIDE"
else
    BASE_VERSION="$(sed -nE 's/^version\/name="([^"]+)"$/\1/p' "$PRESETS_FILE" | head -n1)"
    BASE_VERSION="${BASE_VERSION:-2.0}"
fi

STAMP="$(date -u +%Y%m%d%H%M)"
VERSION_CODE="$(( $(date -u +%s) - 1700000000 ))"
VERSION_NAME="${BASE_VERSION}.${STAMP}"
TAG="${TAG_OVERRIDE:-v${VERSION_NAME}}"

if [[ -n "$APK_OVERRIDE" ]]; then
    APK_PATH="$APK_OVERRIDE"
else
    APK_PATH="$REPO_ROOT/build/traffix-${TAG}-arm64-v8a.apk"
fi

if [[ -z "$NOTES" ]]; then
    GIT_SHA="$(git -C "$REPO_ROOT" rev-parse --short HEAD 2>/dev/null || echo "unknown")"
    NOTES="Signed arm64-v8a Android release build of Traffix (${TAG}, commit ${GIT_SHA})."
fi

if [[ "$DRY_RUN" == "true" ]]; then
    cat <<EOF
[dry-run] Traffix Android release plan:
  repo:          $REPO
  target:        $TARGET
  tag:           $TAG
  version_name:  $VERSION_NAME
  version_code:  $VERSION_CODE
  apk_path:      $APK_PATH
  signing_env:   $SIGNING_ENV
  mode:          $(if [[ -n "$APK_OVERRIDE" ]]; then echo "upload-only"; elif [[ "$BUILD_ONLY" == "true" ]]; then echo "build-only"; else echo "build-and-upload"; fi)
  notes:         $NOTES
EOF
    exit 0
fi

if [[ -z "$APK_OVERRIDE" ]]; then
    if [[ -z "${GODOT_ANDROID_KEYSTORE_RELEASE_PATH:-}" ]]; then
        if [[ ! -f "$SIGNING_ENV" ]]; then
            echo "error: signing env file not found at $SIGNING_ENV" >&2
            echo "       Run './scripts/secrets.sh pull' first (or set GODOT_ANDROID_KEYSTORE_RELEASE_* / TRAFFIX_SIGNING_ENV)." >&2
            exit 1
        fi
        set -a
        # shellcheck source=/dev/null
        source "$SIGNING_ENV"
        set +a
    fi

    if [[ -z "${GODOT_ANDROID_KEYSTORE_RELEASE_PATH:-}" && -f "$REPO_ROOT/.secrets/release.keystore" ]]; then
        export GODOT_ANDROID_KEYSTORE_RELEASE_PATH="$REPO_ROOT/.secrets/release.keystore"
    fi

    if [[ -z "${GODOT_ANDROID_KEYSTORE_RELEASE_PATH:-}" || -z "${GODOT_ANDROID_KEYSTORE_RELEASE_USER:-}" || -z "${GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD:-}" ]]; then
        echo "error: GODOT_ANDROID_KEYSTORE_RELEASE_PATH, _USER, and _PASSWORD must all be set." >&2
        exit 1
    fi

    [[ -f "$GODOT_ANDROID_KEYSTORE_RELEASE_PATH" ]] || {
        echo "error: release keystore not found at $GODOT_ANDROID_KEYSTORE_RELEASE_PATH" >&2
        exit 1
    }

    command -v godot >/dev/null 2>&1 || { echo "error: godot is required" >&2; exit 1; }

    TMP_PRESETS="$(mktemp)"
    cp -p "$PRESETS_FILE" "$TMP_PRESETS"
    restore_presets() {
        cp -p "$TMP_PRESETS" "$PRESETS_FILE"
        rm -f "$TMP_PRESETS"
    }
    trap restore_presets EXIT

    sed -i -E \
        -e "s|^version/code=[0-9]+$|version/code=${VERSION_CODE}|" \
        -e "s|^version/name=\"[^\"]*\"$|version/name=\"${VERSION_NAME}\"|" \
        "$PRESETS_FILE"

    mkdir -p "$REPO_ROOT/build"
    echo "Exporting signed release APK ($VERSION_NAME, code $VERSION_CODE) -> $APK_PATH"
    godot --headless --path "$REPO_ROOT" --export-release "Android" "$APK_PATH"

    restore_presets
    trap - EXIT
fi

verify_apk "$APK_PATH"

SIZE_BYTES="$(stat -c%s "$APK_PATH")"
SIZE_HUMAN="$(numfmt --to=iec-i --suffix=B "$SIZE_BYTES" 2>/dev/null || echo "${SIZE_BYTES}B")"
SHA256="$(sha256sum "$APK_PATH" | awk '{print $1}')"

echo "APK ready: $APK_PATH"
echo "  size:   $SIZE_HUMAN ($SIZE_BYTES bytes)"
echo "  sha256: $SHA256"

if [[ "$BUILD_ONLY" == "true" ]]; then
    exit 0
fi

GH="$(find_gh)" || { echo "error: gh CLI not found (set GH_BIN or install GitHub plugin/CLI)" >&2; exit 1; }

echo "Creating GitHub release $TAG on $REPO (target: $TARGET)..."
"$GH" release create "$TAG" "$APK_PATH" \
    -R "$REPO" \
    --target "$TARGET" \
    --title "Traffix $TAG" \
    --notes "$NOTES"
