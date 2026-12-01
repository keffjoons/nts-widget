#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd -P)"
DEFAULT_REPO="$(cd "$SCRIPT_DIR/../../../.." && pwd -P)"
DEV_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
XB="$DEV_DIR/usr/bin/xcodebuild"

SHARED_PREVIEW_SOURCES=(
  "Shared/AppConstants.swift"
  "Shared/NTSLiveMetadataService.swift"
  "Shared/SharedPlayerState.swift"
  "Shared/Station.swift"
  "Shared/Theme.swift"
  "Shared/TunerChrome.swift"
  "Shared/WidgetAction.swift"
)

PREVIEW_RENDERER="scripts/render-v2.swift"
HOST_APP_SOURCE="NTSWidgetHost/NTSWidgetHostApp.swift"
XCTEST_GUARD_LOG="host services skipped for XCTest"

# Hardware faceplate with AirPlay output picker (PR #1).
EXPECTED_HARDWARE_PREVIEWS=(
  "01-medium-nts1.png:676:296"
  "02-medium-mixtape.png:676:296"
  "03-large-nts1.png:676:708"
  "04-large-mixtape.png:676:708"
  "05-large-volume-low.png:676:708"
  "06-medium-mixtape-paused.png:676:296"
)

# Simplified faceplate with two permanent live lanes (PR #3).
EXPECTED_TWO_LANE_PREVIEWS=(
  "01-medium-nts1-playing.png:688:328"
  "02-medium-nts2-playing.png:688:328"
  "03-medium-mixtape-playing.png:688:328"
  "04-medium-mixtape-paused.png:688:328"
  "05-medium-idle.png:688:328"
  "06-medium-short-titles.png:688:328"
  "07-medium-long-and-missing.png:688:328"
  "08-medium-reduce-motion.png:688:328"
  "09-medium-mixtape-connecting.png:688:328"
  "10-large-nts1-playing.png:688:688"
  "11-large-nts2-playing.png:688:688"
  "12-large-mixtape-playing.png:688:688"
  "13-large-mixtape-paused.png:688:688"
  "14-large-idle.png:688:688"
  "15-large-long-and-missing.png:688:688"
  "16-large-nts1-failed.png:688:688"
)

# Right-to-left marquee scrub frames and looping GIFs for the two-lane layout.
EXPECTED_TWO_LANE_MOTION=(
  "medium-marquee-rtl-000.png:688:328"
  "medium-marquee-rtl-025.png:688:328"
  "medium-marquee-rtl-050.png:688:328"
  "medium-marquee-rtl-075.png:688:328"
  "medium-marquee-rtl-100.png:688:328"
  "medium-marquee-rtl.gif:688:328"
  "large-marquee-rtl-000.png:688:688"
  "large-marquee-rtl-025.png:688:688"
  "large-marquee-rtl-050.png:688:688"
  "large-marquee-rtl-075.png:688:688"
  "large-marquee-rtl-100.png:688:688"
  "large-marquee-rtl.gif:688:688"
)

usage() {
  cat <<'EOF'
Usage: verify-nts-widget.sh <command> [options]

Commands:
  doctor         Read-only environment, repo, entitlement, and runtime check.
  build-preview  Compile scripts/render-v2.swift with Shared/ sources into scratch dir.
  test           Run xcodebuild unit tests with isolated DerivedData and persistent logs/xcresult.
                 Refuses to run unless the host app skips its services under XCTest.
  render         Build and run the renderer, validate the layout's exact PNG (and motion) set, write manifest.
  run            Execute doctor, test, render, and scratch cleanup end to end.
  cleanup        Delete only the disposable scratch directory. Never deletes evidence.

Options:
  --repo <dir>         Repo checkout path (default: repo containing this script)
  --out-dir <dir>      Persistent evidence directory outside the repo
  --scratch-dir <dir>  Disposable build/scratch directory outside the repo
  --only <spec>        Pass -only-testing:<spec> to xcodebuild test (repeatable)
  -h, --help           Show this help text
EOF
}

die() {
  echo "error: $*" >&2
  exit 1
}

is_inside_dir() {
  local base="$1"
  local target="$2"
  python3 - "$base" "$target" <<'PY'
import os, sys
base = os.path.realpath(sys.argv[1])
target = os.path.realpath(sys.argv[2])
sys.exit(0 if target == base or target.startswith(base + os.sep) else 1)
PY
}

assert_outside_repo() {
  local label="$1"
  local repo="$2"
  local target="$3"
  [[ -n "$target" ]] || die "$label path must not be empty"
  if is_inside_dir "$repo" "$target"; then
    die "$label must be outside the repository checkout: $target"
  fi
}

make_run_id() {
  local repo="$1"
  local sha
  sha="$(git -C "$repo" rev-parse --short HEAD 2>/dev/null || echo "nogit")"
  printf '%s-%s-%s' "$(date -u +%Y%m%dT%H%M%SZ)" "$sha" "$$"
}

default_out_dir() {
  local run_id="$1"
  if [[ -n "${VERIFY_NTS_WIDGET_OUT_DIR:-}" ]]; then
    printf '%s' "$VERIFY_NTS_WIDGET_OUT_DIR"
  else
    printf '%s/Documents/Codex/verify-nts-widget/%s' "$HOME" "$run_id"
  fi
}

default_scratch_dir() {
  local run_id="$1"
  local tmp_root="${TMPDIR:-/tmp}"
  tmp_root="${tmp_root%/}"
  printf '%s/verify-nts-widget-scratch-%s' "$tmp_root" "$run_id"
}

# Print the canonical scratch path, or exit non-zero if deleting it could reach
# anything but disposable scratch. `..` components are refused outright, so the
# filesystem and lexical destinations always agree. Only the system aliases
# leading to a temp root (/tmp, /var) may be symlinks; any symlink at or below a
# temp root is refused. Missing leaves resolve through the nearest existing
# ancestor.
canonical_scratch_dir() {
  local repo="$1"
  local scratch="$2"
  local out_dir="${3:-}"
  [[ -n "$scratch" ]] || die "scratch-dir path must not be empty"
  python3 - "$scratch" "$repo" "$out_dir" "$HOME" "${TMPDIR:-}" <<'PY'
import os, sys
scratch_arg, repo_arg, out_arg, home_arg, tmpdir_arg = sys.argv[1:]

def refuse(reason):
    sys.exit(f"error: refusing scratch-dir {scratch_arg}: {reason}")

def contains(parent, child):
    return child == parent or child.startswith(parent.rstrip(os.sep) + os.sep)

if ".." in scratch_arg.split(os.sep):
    refuse("it contains a '..' component")

scratch = os.path.realpath(scratch_arg)
repo = os.path.realpath(repo_arg)
out = os.path.realpath(out_arg) if out_arg else None
temp_roots = {os.path.realpath("/tmp"), os.path.realpath("/private/tmp")}
if tmpdir_arg:
    temp_roots.add(os.path.realpath(tmpdir_arg))

def inside_temp(path):
    return any(path.startswith(root + os.sep) for root in temp_roots)

# Walk every component left to right, resolving each prefix through the
# filesystem exactly as the kernel will.
prefix = "" if os.path.isabs(scratch_arg) else os.getcwd()
for part in scratch_arg.split(os.sep):
    if part in ("", "."):
        continue
    prefix = os.path.join(prefix or os.sep, part)
    if not os.path.islink(prefix):
        continue
    target = os.path.realpath(prefix)
    leads_to_temp = any(contains(target, root) for root in temp_roots)
    parent = os.path.realpath(os.path.dirname(prefix))
    if not leads_to_temp or parent in temp_roots or inside_temp(parent):
        refuse(f"symlink {prefix} -> {target} is not a system alias of a temp root")
    for label, guarded in (("repository", repo), ("out-dir", out)):
        if guarded and contains(guarded, target):
            refuse(f"symlink {prefix} -> {target} resolves inside the {label} {guarded}")

if scratch in {"/", os.path.realpath(home_arg), repo, "/tmp", "/private/tmp"} | temp_roots:
    refuse(f"{scratch} is /, HOME, a temp root, or the repository")
if contains(repo, scratch):
    refuse(f"{scratch} is inside the repository checkout {repo}")
if contains(scratch, repo):
    refuse(f"{scratch} contains the repository checkout {repo}")
if out and (contains(scratch, out) or contains(out, scratch)):
    refuse(f"{scratch} overlaps the evidence out-dir {out}")
if not inside_temp(scratch):
    refuse(f"{scratch} is not strictly inside {' or '.join(sorted(temp_roots))}")
print(scratch)
PY
}

cleanup_scratch() {
  local repo="$1"
  local scratch="$2"
  local out_dir="${3:-}"
  [[ -n "$scratch" ]] || die "cleanup requires --scratch-dir"
  local real_scratch
  real_scratch="$(canonical_scratch_dir "$repo" "$scratch" "$out_dir")" || exit 1
  if [[ -d "$real_scratch" ]]; then
    python3 -c 'import shutil, sys; shutil.rmtree(sys.argv[1])' "$real_scratch" || return 1
    echo "cleaned scratch: $real_scratch"
  else
    echo "scratch already absent: $real_scratch"
  fi
}

# Identify the widget layout from the shared view, not from the renderer, so a
# renderer that stops writing a fixture fails the manifest check.
preview_layout() {
  local chrome="$1/Shared/TunerChrome.swift"
  if [[ ! -f "$chrome" ]]; then
    echo "unknown"
  elif grep -qE '^enum LiveLane[: ]' "$chrome"; then
    echo "two-lane"
  elif grep -qE '^[[:space:]]*var usesContainerShape: Bool[[:space:]]*=' "$chrome"; then
    echo "hardware"
  else
    echo "unknown"
  fi
}

# Comment-aware: a commented-out, nested, or late guard does not count.
has_xctest_guard() {
  python3 "$SCRIPT_DIR/check_xctest_guard.py" "$1/$HOST_APP_SOURCE"
}

cmd_doctor() {
  local repo="$1"
  local failures=0

  echo "=== verify-nts-widget doctor ==="
  echo "repo: $repo"
  echo "developer_dir: $DEV_DIR"

  if [[ -x "$XB" ]]; then
    echo "xcodebuild: $(DEVELOPER_DIR="$DEV_DIR" "$XB" -version | tr '\n' ' ' | sed 's/ $//')"
  else
    echo "FAIL: xcodebuild not executable at $XB" >&2
    failures=$((failures + 1))
  fi

  if DEVELOPER_DIR="$DEV_DIR" xcrun swiftc --version >/dev/null 2>&1; then
    echo "swiftc: $(DEVELOPER_DIR="$DEV_DIR" xcrun swiftc --version 2>&1 | head -n 1)"
  else
    echo "FAIL: xcrun swiftc unavailable under $DEV_DIR" >&2
    failures=$((failures + 1))
  fi

  local layout rel
  layout="$(preview_layout "$repo")"
  echo "preview_layout: $layout"
  if [[ "$layout" == "unknown" ]]; then
    echo "FAIL: unrecognized TunerWidgetView layout; add its PNG set to verify-nts-widget.sh" >&2
    failures=$((failures + 1))
  fi
  if has_xctest_guard "$repo"; then
    echo "xctest_host_guard: ok"
  else
    echo "FAIL: $HOST_APP_SOURCE does not skip host services under XCTest" >&2
    failures=$((failures + 1))
  fi
  for rel in "NTSWidgetHost.xcodeproj" "$PREVIEW_RENDERER" "${SHARED_PREVIEW_SOURCES[@]}"; do
    if [[ ! -e "$repo/$rel" ]]; then
      echo "FAIL: missing required path $repo/$rel" >&2
      failures=$((failures + 1))
    fi
  done

  local icon_dir="$repo/NTSWidgetExtension/MixtapeIcons"
  local icon_count=0
  if [[ -d "$icon_dir" ]]; then
    icon_count="$(find "$icon_dir" -maxdepth 1 -name '*.png' | wc -l | tr -d ' ')"
  fi
  echo "mixtape_icons: $icon_count ($icon_dir)"
  if [[ "$icon_count" -ne 16 ]]; then
    echo "FAIL: expected 16 PNG icons in $icon_dir, found $icon_count" >&2
    failures=$((failures + 1))
  fi

  local host_ents="$repo/NTSWidgetHost/NTSWidgetHost.entitlements"
  local ext_ents="$repo/NTSWidgetExtension/NTSWidgetExtension.entitlements"
  local host_plist="$repo/NTSWidgetHost/Info.plist"

  if grep -qE '<key>(com\.apple\.application-identifier|com\.apple\.developer\.team-identifier|keychain-access-groups|com\.apple\.security\.application-groups)</key>' "$host_ents" "$ext_ents"; then
    echo "FAIL: profile-dependent entitlement found in entitlements plist" >&2
    failures=$((failures + 1))
  else
    echo "entitlements_profile_check: ok (no profile-dependent keys)"
  fi

  if grep -q '<key>com.apple.security.app-sandbox</key>' "$ext_ents"; then
    echo "extension_sandbox: ok"
  else
    echo "FAIL: com.apple.security.app-sandbox missing from $ext_ents" >&2
    failures=$((failures + 1))
  fi

  if grep -q '<string>ntsradio</string>' "$host_plist"; then
    echo "url_scheme: ok (ntsradio)"
  else
    echo "FAIL: ntsradio URL scheme missing from $host_plist" >&2
    failures=$((failures + 1))
  fi

  if git -C "$repo" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "git_branch: $(git -C "$repo" branch --show-current)"
    echo "git_head: $(git -C "$repo" rev-parse HEAD)"
    echo "git_dirty_entries: $(git -C "$repo" status --porcelain | wc -l | tr -d ' ')"
  fi

  if [[ -d "/Applications/NTS Radio.app" ]]; then
    echo "installed_app: present (/Applications/NTS Radio.app; untouched by verification)"
  else
    echo "installed_app: absent (/Applications/NTS Radio.app)"
  fi

  local running_pids
  running_pids="$(pgrep -f "/Applications/NTS Radio.app" 2>/dev/null | tr '\n' ' ' | sed 's/ $//' || true)"
  if [[ -n "$running_pids" ]]; then
    echo "installed_app_pids: $running_pids (read-only observation; never stopped)"
  else
    echo "installed_app_pids: none"
  fi

  if [[ "$failures" -gt 0 ]]; then
    die "doctor found $failures problem(s)"
  fi
  echo "doctor: PASS"
}

cmd_build_preview() {
  local repo="$1"
  local scratch="$2"
  scratch="$(canonical_scratch_dir "$repo" "$scratch")" || exit 1
  mkdir -p "$scratch"

  local bin="$scratch/render-preview"
  local sources=() rel
  for rel in "${SHARED_PREVIEW_SOURCES[@]}"; do
    sources+=("$repo/$rel")
  done
  sources+=("$repo/$PREVIEW_RENDERER")

  # Never leave an older binary behind for render to run after a failed compile.
  rm -f "$bin"
  echo "preview_renderer: $PREVIEW_RENDERER"
  if ! DEVELOPER_DIR="$DEV_DIR" xcrun swiftc -parse-as-library "${sources[@]}" -o "$bin"; then
    echo "error: $PREVIEW_RENDERER failed to compile against Shared/" >&2
    return 1
  fi
  echo "built_preview_binary: $bin"
}

cmd_render() {
  local repo="$1"
  local out_dir="$2"
  local scratch="$3"
  assert_outside_repo "out-dir" "$repo" "$out_dir"
  scratch="$(canonical_scratch_dir "$repo" "$scratch" "$out_dir")" || exit 1

  local layout expected_previews expected_motion=()
  layout="$(preview_layout "$repo")"
  case "$layout" in
    hardware) expected_previews=("${EXPECTED_HARDWARE_PREVIEWS[@]}") ;;
    two-lane)
      expected_previews=("${EXPECTED_TWO_LANE_PREVIEWS[@]}")
      expected_motion=("${EXPECTED_TWO_LANE_MOTION[@]}")
      ;;
    *) die "unrecognized TunerWidgetView layout in $repo/Shared/TunerChrome.swift; add its PNG set to verify-nts-widget.sh" ;;
  esac

  local previews_dir="$out_dir/previews"
  local motion_dir="$out_dir/motion"
  if compgen -G "$previews_dir/*.png" >/dev/null || compgen -G "$motion_dir/*" >/dev/null; then
    die "previews already exist in $previews_dir or $motion_dir (use a fresh --out-dir)"
  fi
  mkdir -p "$previews_dir" "$scratch"

  local icons_dir="$repo/NTSWidgetExtension/MixtapeIcons"
  [[ -s "$icons_dir/poolside.png" ]] || die "missing or empty mixtape icon: $icons_dir/poolside.png"
  echo "preview_layout: $layout"
  if ! cmd_build_preview "$repo" "$scratch" 2>&1 | tee "$out_dir/build-preview.log"; then
    die "renderer build failed (log: $out_dir/build-preview.log)"
  fi

  local render_log="$out_dir/render-preview.log"
  local render_args=()
  [[ ${#expected_motion[@]} -gt 0 ]] && render_args+=(--motion-dir "$motion_dir")
  [[ -d "$repo/Fonts" ]] && render_args+=(--fonts-dir "$repo/Fonts")
  if ! "$scratch/render-preview" "$previews_dir" "$icons_dir" ${render_args[@]+"${render_args[@]}"} 2>&1 | tee "$render_log"; then
    die "renderer exited non-zero (log: $render_log)"
  fi

  local manifest="$previews_dir/manifest.txt"
  printf '# layout=%s renderer=%s\n' "$layout" "$PREVIEW_RENDERER" > "$manifest"
  validate_image_set "$previews_dir" "$layout" "$manifest" "${expected_previews[@]}"

  if [[ ${#expected_motion[@]} -gt 0 ]]; then
    validate_image_set "$motion_dir" "$layout" "$manifest" "${expected_motion[@]}"
    local family frames
    for family in medium large; do
      # Progress 1.0 is one whole loop, so it must draw the same pixels as 0.0.
      cmp -s "$motion_dir/$family-marquee-rtl-000.png" "$motion_dir/$family-marquee-rtl-100.png" \
        || die "$family marquee loop is not seamless: progress 0 and 1 frames differ"
      cmp -s "$motion_dir/$family-marquee-rtl-000.png" "$motion_dir/$family-marquee-rtl-050.png" \
        && die "$family marquee does not move: progress 0 and 0.5 frames are identical"
      # Match the renderer's whole "wrote <path> (<n> frames)" line by prefix, so
      # a path containing spaces is never split into fields. ENVIRON, unlike
      # awk -v, does not interpret backslashes in the path.
      frames="$(GIF_LINE_PREFIX="wrote $motion_dir/$family-marquee-rtl.gif (" awk '
        index($0, ENVIRON["GIF_LINE_PREFIX"]) == 1 {
          rest = substr($0, length(ENVIRON["GIF_LINE_PREFIX"]) + 1)
          if (rest ~ /^[0-9]+ frames\)$/) { sub(/ frames\)$/, "", rest); print rest }
        }' "$render_log")"
      [[ "$frames" == 32 ]] || die "$family-marquee-rtl.gif has '${frames:-no}' frames (need 32)"
      echo "$family marquee: seamless loop, $frames GIF frames"
    done
  fi

  echo "preview_count: ${#expected_previews[@]}"
  echo "motion_count: ${#expected_motion[@]}"
  echo "preview_manifest: $manifest"
}

# Fail unless <dir> holds exactly the expected files, each non-empty and of
# the expected pixel size. Appends one tab-delimited manifest line per file.
validate_image_set() {
  local dir="$1" layout="$2" manifest="$3"
  shift 3
  local entry name exp_w exp_h path bytes act_w act_h expected_names=" "
  for entry in "$@"; do
    IFS=':' read -r name exp_w exp_h <<< "$entry"
    expected_names+="$name "
    path="$dir/$name"
    [[ -s "$path" ]] || die "missing or empty image: $path"
    bytes="$(stat -f %z "$path")"
    act_w="$(sips -g pixelWidth "$path" | awk '$1 == "pixelWidth:" { print $2 }')"
    act_h="$(sips -g pixelHeight "$path" | awk '$1 == "pixelHeight:" { print $2 }')"
    if [[ "$act_w" != "$exp_w" || "$act_h" != "$exp_h" ]]; then
      die "unexpected dimensions for $path: got ${act_w}x${act_h}, expected ${exp_w}x${exp_h}"
    fi
    # Tab-delimited so a path containing spaces stays one field.
    printf '%s\t%sx%s\t%s bytes\n' "$path" "$act_w" "$act_h" "$bytes" >> "$manifest"
  done

  for path in "$dir"/*; do
    name="$(basename "$path")"
    [[ "$name" == "manifest.txt" ]] && continue
    [[ "$expected_names" == *" $name "* ]] || die "unexpected file for $layout layout: $path"
  done
}

cmd_test() {
  local repo="$1"
  local out_dir="$2"
  local scratch="$3"
  shift 3

  assert_outside_repo "out-dir" "$repo" "$out_dir"
  scratch="$(canonical_scratch_dir "$repo" "$scratch" "$out_dir")" || exit 1
  mkdir -p "$out_dir" "$scratch"

  # Hosted tests launch the host app; without the guard it would start the
  # production player and write the installed widget's shared state.
  has_xctest_guard "$repo" || die "$HOST_APP_SOURCE does not skip host services under XCTest; refusing to run hosted tests"

  local result_bundle="$out_dir/test-results.xcresult"
  local test_log="$out_dir/xcodebuild-test.log"
  [[ ! -e "$result_bundle" ]] || die "result bundle already exists (use a fresh --out-dir): $result_bundle"

  local only_args=()
  if [[ $# -gt 0 ]]; then
    local spec
    for spec in "$@"; do
      [[ -n "$spec" ]] && only_args+=("-only-testing:$spec")
    done
  fi

  set +e
  if [[ ${#only_args[@]} -gt 0 ]]; then
    DEVELOPER_DIR="$DEV_DIR" "$XB" \
      -project "$repo/NTSWidgetHost.xcodeproj" \
      -scheme NTSWidgetHost \
      -destination 'platform=macOS' \
      -derivedDataPath "$scratch/DerivedData" \
      -resultBundlePath "$result_bundle" \
      "${only_args[@]}" \
      test 2>&1 | tee "$test_log"
  else
    DEVELOPER_DIR="$DEV_DIR" "$XB" \
      -project "$repo/NTSWidgetHost.xcodeproj" \
      -scheme NTSWidgetHost \
      -destination 'platform=macOS' \
      -derivedDataPath "$scratch/DerivedData" \
      -resultBundlePath "$result_bundle" \
      test 2>&1 | tee "$test_log"
  fi
  local status=${PIPESTATUS[0]}
  set -e

  local align_paths
  align_paths="$(awk '/ALIGNMENT_RENDER: / { sub(/^.*ALIGNMENT_RENDER: /, ""); print }' "$test_log" | sort -u || true)"
  if [[ -n "$align_paths" ]]; then
    mkdir -p "$out_dir/alignment"
    while IFS= read -r align_file; do
      [[ -f "$align_file" ]] && cp "$align_file" "$out_dir/alignment/"
    done <<< "$align_paths"
  fi

  if [[ "$status" -ne 0 ]]; then
    die "xcodebuild test failed with exit $status (log: $test_log)"
  fi
  grep -q "$XCTEST_GUARD_LOG" "$test_log" || die "test host never logged '$XCTEST_GUARD_LOG' (log: $test_log)"
  if grep -qE "Test Case .* skipped|tests? skipped" "$test_log"; then
    die "xcodebuild test skipped tests; every test must run (log: $test_log)"
  fi

  echo "xctest_host_guard_log: ok"
  echo "tests: $(grep -E 'Executed [0-9]+ tests?, with' "$test_log" | tail -n 1 | sed 's/^[[:space:]]*//')"
  echo "test_log: $test_log"
  echo "result_bundle: $result_bundle"
}

main() {
  [[ $# -ge 1 ]] || { usage; exit 1; }
  local cmd="$1"
  shift

  if [[ "$cmd" == "-h" || "$cmd" == "--help" ]]; then
    usage
    exit 0
  fi

  local repo="$DEFAULT_REPO"
  local out_dir=""
  local scratch_dir=""
  local only_specs=()

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --repo)
        [[ $# -ge 2 ]] || die "--repo requires a directory"
        repo="$2"
        shift 2
        ;;
      --out-dir)
        [[ $# -ge 2 ]] || die "--out-dir requires a directory"
        out_dir="$2"
        shift 2
        ;;
      --scratch-dir)
        [[ $# -ge 2 ]] || die "--scratch-dir requires a directory"
        scratch_dir="$2"
        shift 2
        ;;
      --only)
        [[ $# -ge 2 ]] || die "--only requires a test identifier"
        only_specs+=("$2")
        shift 2
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        die "unknown option: $1"
        ;;
    esac
  done

  repo="$(cd "$repo" && pwd -P)"
  local run_id
  run_id="$(make_run_id "$repo")"

  case "$cmd" in
    doctor)
      cmd_doctor "$repo"
      ;;
    build-preview)
      [[ -n "$scratch_dir" ]] || scratch_dir="$(default_scratch_dir "$run_id")"
      cmd_build_preview "$repo" "$scratch_dir"
      ;;
    test)
      [[ -n "$out_dir" ]] || out_dir="$(default_out_dir "$run_id")"
      [[ -n "$scratch_dir" ]] || scratch_dir="$(default_scratch_dir "$run_id")"
      if [[ ${#only_specs[@]} -gt 0 ]]; then
        cmd_test "$repo" "$out_dir" "$scratch_dir" "${only_specs[@]}"
      else
        cmd_test "$repo" "$out_dir" "$scratch_dir"
      fi
      ;;
    render)
      [[ -n "$out_dir" ]] || out_dir="$(default_out_dir "$run_id")"
      [[ -n "$scratch_dir" ]] || scratch_dir="$(default_scratch_dir "$run_id")"
      cmd_render "$repo" "$out_dir" "$scratch_dir"
      ;;
    cleanup)
      cleanup_scratch "$repo" "$scratch_dir" "$out_dir"
      ;;
    run)
      [[ -n "$out_dir" ]] || out_dir="$(default_out_dir "$run_id")"
      [[ -n "$scratch_dir" ]] || scratch_dir="$(default_scratch_dir "$run_id")"
      assert_outside_repo "out-dir" "$repo" "$out_dir"
      scratch_dir="$(canonical_scratch_dir "$repo" "$scratch_dir" "$out_dir")" || exit 1
      mkdir -p "$out_dir" "$scratch_dir"
      trap 'cleanup_scratch "$repo" "$scratch_dir" "$out_dir"' EXIT

      cmd_doctor "$repo" | tee "$out_dir/doctor.log"
      if [[ ${#only_specs[@]} -gt 0 ]]; then
        cmd_test "$repo" "$out_dir" "$scratch_dir" "${only_specs[@]}"
      else
        cmd_test "$repo" "$out_dir" "$scratch_dir"
      fi
      cmd_render "$repo" "$out_dir" "$scratch_dir"

      cleanup_scratch "$repo" "$scratch_dir" "$out_dir"
      trap - EXIT

      [[ -f "$out_dir/doctor.log" ]] || die "missing doctor.log after cleanup"
      [[ -f "$out_dir/xcodebuild-test.log" ]] || die "missing xcodebuild-test.log after cleanup"
      [[ -d "$out_dir/test-results.xcresult" ]] || die "missing test-results.xcresult after cleanup"
      [[ -f "$out_dir/previews/manifest.txt" ]] || die "missing previews/manifest.txt after cleanup"

      echo "=== verify-nts-widget complete ==="
      echo "evidence_dir: $out_dir"
      ;;
    *)
      die "unknown command: $cmd"
      ;;
  esac
}

main "$@"
