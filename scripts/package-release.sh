#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

die() {
  echo "error: $*" >&2
  exit 1
}

PUBLISH=0
VERSION=""
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --sign-identity|--notary-profile)
      [[ $# -ge 2 && -n "$2" && "$2" != --* ]] || die "$1 needs a value"
      if [[ "$1" == --sign-identity ]]; then
        SIGN_IDENTITY="$2"
      else
        NOTARY_PROFILE="$2"
      fi
      shift 2
      ;;
    --publish) PUBLISH=1; shift ;;
    -h|--help)
      cat <<'USAGE'
Usage: ./scripts/package-release.sh [version] [--sign-identity IDENTITY]
                                    [--notary-profile PROFILE] [--publish]

Build a universal macOS disk image in dist/. Version defaults to the host's
Release MARKETING_VERSION. Signing defaults to SIGN_IDENTITY or "-" (ad hoc).
Developer ID builds can use NOTARY_PROFILE or --notary-profile to notarize.
--publish uploads the disk image to the GitHub release for v<version>.
USAGE
      exit 0
      ;;
    -*) die "unknown option: $1" ;;
    *)
      [[ -z "$VERSION" && -n "$1" ]] || die "unexpected argument: $1"
      VERSION="$1"
      shift
      ;;
  esac
done

if [[ -n "$NOTARY_PROFILE" && "$SIGN_IDENTITY" == "-" ]]; then
  die "--notary-profile requires a non-ad-hoc --sign-identity"
fi

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
XB="$DEVELOPER_DIR/usr/bin/xcodebuild"
[[ -x "$XB" ]] || die "Xcode not found at $DEVELOPER_DIR"
if [[ "$PUBLISH" -eq 1 ]]; then
  command -v gh >/dev/null 2>&1 || die "gh CLI required for --publish"
fi

WORK="$(mktemp -d /tmp/nts-widget-release.XXXXXX)"
cleanup() {
  python3 - "$WORK" <<'PY'
import shutil
import sys

shutil.rmtree(sys.argv[1])
PY
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

DERIVED="$WORK/DerivedData"
DMG_STAGE="$WORK/stage"
APP_SRC="$DERIVED/Build/Products/Release/NTSWidgetHost.app"
APP_DST="$DMG_STAGE/NTS Radio.app"
APEX="$APP_DST/Contents/PlugIns/NTSWidgetExtension.appex"

# The project uses manual signing with an empty development team. Build ad hoc
# with Xcode, then apply the release identity explicitly with codesign.
BUILD_ARGS=(
  -project NTSWidgetHost.xcodeproj
  -scheme NTSWidgetHost
  -configuration Release
  -derivedDataPath "$DERIVED"
  -destination 'generic/platform=macOS'
  'ARCHS=arm64 x86_64'
  ONLY_ACTIVE_ARCH=NO
  "CODE_SIGN_IDENTITY=-"
)

if [[ -z "$VERSION" ]]; then
  VERSION="$(
    "$XB" "${BUILD_ARGS[@]}" -showBuildSettings -json |
      python3 -c 'import json, sys; print(next(target["buildSettings"]["MARKETING_VERSION"] for target in json.load(sys.stdin) if target["target"] == "NTSWidgetHost"))'
  )"
fi
VERSION="${VERSION#v}"
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+){1,2}([-+][0-9A-Za-z]+([.-][0-9A-Za-z]+)*)?$ ]] ||
  die "invalid version: $VERSION"
TAG="v$VERSION"
DMG_NAME="NTS-Radio-$VERSION.dmg"
DMG_PATH="$WORK/$DMG_NAME"
DIST="$ROOT/dist"

echo "==> Building universal Release $TAG"
"$XB" "${BUILD_ARGS[@]}" "MARKETING_VERSION=$VERSION" build
[[ -d "$APP_SRC" ]] || die "built app missing: $APP_SRC"

echo "==> Staging and signing the app"
mkdir -p "$DMG_STAGE"
ditto "$APP_SRC" "$APP_DST"
find "$APP_DST" \( -name '*.provisionprofile' -o -name '*.mobileprovision' \) -type f -delete

if [[ "$SIGN_IDENTITY" == "-" ]]; then
  SIGN_ARGS=(--force --sign - --timestamp=none)
else
  SIGN_ARGS=(--force --sign "$SIGN_IDENTITY" --options runtime --timestamp)
fi

# Sign the extension before its enclosing host. Use the project entitlements.
codesign "${SIGN_ARGS[@]}" --entitlements NTSWidgetExtension/NTSWidgetExtension.entitlements "$APEX"
codesign "${SIGN_ARGS[@]}" --entitlements NTSWidgetHost/NTSWidgetHost.entitlements "$APP_DST"
codesign --verify --deep --strict --verbose=2 "$APP_DST"

echo "==> Verifying staged bundles"
lipo -info "$APP_DST/Contents/MacOS/NTSWidgetHost"
lipo -info "$APEX/Contents/MacOS/NTSWidgetExtension"
python3 - "$APP_DST" "$APEX" <<'PY'
from pathlib import Path
import plistlib
import subprocess
import sys

host, extension = map(Path, sys.argv[1:])
architectures = {"arm64", "x86_64"}


def check(condition, message):
    if not condition:
        sys.exit(f"error: {message}")


bundles = (
    (host, "NTSWidgetHost", {}),
    (extension, "NTSWidgetExtension", {"com.apple.security.app-sandbox": True}),
)
for bundle, executable, expected in bundles:
    binary = bundle / "Contents/MacOS" / executable
    slices = subprocess.check_output(["lipo", "-archs", binary], text=True).split()
    check(set(slices) == architectures, f"{bundle.name} has unexpected architectures: {slices}")

    for arch in sorted(architectures):
        entitlements = subprocess.check_output(
            ["codesign", "--display", "--architecture", arch, "--xml", "--entitlements", "-", bundle],
        )
        actual = plistlib.loads(entitlements) if entitlements else {}
        check(actual == expected, f"{bundle.name} ({arch}) has unexpected entitlements: {actual}")
        # Python considers a boolean equal to the integer 1. Require a plist boolean.
        if expected:
            check(actual["com.apple.security.app-sandbox"] is True, "sandbox entitlement is not true")
        print(f"{bundle.name} ({arch}) entitlements: {actual}")

    resources = bundle / "Contents/Resources"
    for name in ("DepartureMono-Regular.otf", "OFL.txt", "Assets.car"):
        files = list(resources.rglob(name))
        check(any(file.is_file() and file.stat().st_size for file in files), f"{bundle.name} missing {name}")

profiles = [path for path in host.rglob("*") if path.suffix in {".provisionprofile", ".mobileprovision"}]
check(not profiles, f"embedded provisioning profiles: {profiles}")
print("Provisioning profiles: 0")

host_audio = [path for path in host.rglob("*.caf") if path.is_file() and extension not in path.parents]
extension_audio = [path for path in extension.rglob("*.caf") if path.is_file()]
manifest = host / "Contents/Resources/SFX/manifest.json"
check(len(host_audio) == 7 and all(path.stat().st_size for path in host_audio), f"expected seven host CAFs, got {len(host_audio)}")
check(manifest.is_file() and manifest.stat().st_size, "host missing SFX/manifest.json")
check(not extension_audio, f"expected zero extension CAFs, got {len(extension_audio)}")
print("SFX: 7 host CAFs and manifest, 0 extension CAFs")
print("Both bundles contain Departure Mono, OFL.txt and Assets.car")
PY

echo "==> Starting the staged host for 3 seconds"
NTS_SKIP_SETUP_PROMPT=1 NTS_RELEASE_SMOKE_TEST=1 python3 - "$APP_DST/Contents/MacOS/NTSWidgetHost" "$WORK" <<'PY'
import subprocess
import sys

with subprocess.Popen([sys.argv[1]], cwd=sys.argv[2]) as host:
    try:
        status = host.wait(timeout=3)
    except subprocess.TimeoutExpired:
        print("Staged launch smoke test passed")
    else:
        sys.exit(f"error: staged host exited during launch (status {status})")
    finally:
        if host.poll() is None:
            host.terminate()
            try:
                host.wait(timeout=5)
            except subprocess.TimeoutExpired:
                host.kill()
                host.wait()
PY

ln -s /Applications "$DMG_STAGE/Applications"
if [[ "$SIGN_IDENTITY" == "-" ]]; then
  GATEKEEPER='This build uses an ad-hoc signature and is not notarized. If macOS blocks the app, see System Settings → Privacy & Security → Open Anyway.'
elif [[ -n "$NOTARY_PROFILE" ]]; then
  GATEKEEPER='This build is Developer ID signed and notarized by Apple.'
else
  GATEKEEPER='This build is Developer ID signed and is not notarized. If macOS blocks the app, see System Settings → Privacy & Security → Open Anyway.'
fi

cat > "$DMG_STAGE/How to install.txt" <<EOF
NTS Radio for macOS

1. Drag NTS Radio onto Applications.
2. Open NTS Radio from Applications once.
3. Right-click the Desktop, choose Edit Widgets…, and search for NTS.
   Add the Medium or Large widget.

NTS Radio stays running in the background with no Dock icon.
Requires macOS 14 or later on an Apple Silicon or Intel Mac.

$GATEKEEPER
EOF

echo "==> Creating $DMG_NAME"
CREATED_DMG="$WORK/created-$DMG_NAME"
hdiutil create -volname "NTS Radio" -srcfolder "$DMG_STAGE" -ov -format UDZO "$CREATED_DMG"
# The disk image helper can keep a lock on the inode after create exits.
# Copy the image so signing and mounting the published file can start immediately.
cp -p "$CREATED_DMG" "$DMG_PATH"

if [[ "$SIGN_IDENTITY" != "-" ]]; then
  codesign --force --sign "$SIGN_IDENTITY" --timestamp "$DMG_PATH"
  codesign --verify --strict "$DMG_PATH"
  if [[ -n "$NOTARY_PROFILE" ]]; then
    xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG_PATH"
    xcrun stapler validate "$DMG_PATH"
    spctl --assess --type open --context context:primary-signature -v "$DMG_PATH"
  fi
fi

mkdir -p "$DIST"
mv -f "$DMG_PATH" "$DIST/$DMG_NAME"
echo "Done: $DIST/$DMG_NAME"
ls -lh "$DIST/$DMG_NAME"

if [[ "$PUBLISH" -eq 1 ]]; then
  echo "==> Publishing GitHub release $TAG"
  NOTES="$WORK/release-notes.md"
  cat > "$NOTES" <<EOF
## NTS Radio $VERSION

A hardware-inspired macOS desktop widget for NTS 1, NTS 2 and all 16 Infinite
Mixtapes. Medium and Large widgets feature live show details, a knurled jog
wheel with center-cap play/pause, tactile sound effects and a per-app AirPlay
output picker.

### Install

1. Download and open **$DMG_NAME**, then drag **NTS Radio** onto **Applications**.
2. Open **NTS Radio** from Applications once.
3. Right-click your Desktop, choose **Edit Widgets…**, and add **NTS** in Medium or Large.

$GATEKEEPER

Requires macOS 14 or later on an Apple Silicon or Intel Mac.
Unofficial NTS fan project.
EOF
  if gh release view "$TAG" >/dev/null 2>&1; then
    gh release upload "$TAG" "$DIST/$DMG_NAME" --clobber
    gh release edit "$TAG" --notes-file "$NOTES"
  else
    gh release create "$TAG" "$DIST/$DMG_NAME" \
      --target "$(git rev-parse HEAD)" --title "NTS Radio $VERSION" --notes-file "$NOTES"
  fi
  gh release view "$TAG" --json url -q .url
fi
