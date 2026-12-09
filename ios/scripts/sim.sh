#!/usr/bin/env bash
# FliPhoto iOS dev loop on the simulator: build, install, launch with debug arguments, screenshot.
#
#   ios/scripts/sim.sh build                         Debug build for the simulator
#   ios/scripts/sim.sh run [app args...]             build + boot + install + launch (+ screenshot)
#        e.g. ios/scripts/sim.sh run -demo 1 -screen book -page 8 -orient left
#   ios/scripts/sim.sh launch [app args...]          relaunch the installed app with new arguments
#        Cleanup labs with demo data:
#        -demo 1 -screen cleanup
#        -demo 1 -screen stats [-empty 1]
#        -demo 1 -screen compare [-start demo/0] [-orient left]
#        -demo 1 -screen trash
#   ios/scripts/sim.sh ipad <cmd> [args...]          run any command on iPad Pro (sets FP_SIM_FAMILY=ipad)
#        e.g. ios/scripts/sim.sh ipad run -demo 1 -screen home
#   ios/scripts/sim.sh shot <name>                   screenshot → ios/.shots/<name>.png
#   ios/scripts/sim.sh record <name> <seconds>       screen recording → ios/.shots/<name>.mov
#   ios/scripts/sim.sh log [minutes]                 the app's log lines (subsystem app.fliphoto)
#   ios/scripts/sim.sh test                          swift test of FliPhotoKit (macOS)
#   ios/scripts/sim.sh uitest [testName...]          run XCUITests on the simulator, export screenshots
#        e.g. ios/scripts/sim.sh uitest testHomeWheelAndOpenBook
#        e.g. ios/scripts/sim.sh ipad uitest
#   ios/scripts/sim.sh devices                       simulators that can be used
#   ios/scripts/sim.sh widgets <step> [arg]          drive the Home Screen with WidgetGalleryUITests
#        (skipped by `uitest`; screenshots → ios/.shots/widgets/<FP_WIDGET_TAG_>name.png)
#        widgets gallery            every FliPhoto page of the widget gallery (gallery_00 … 09 / 11 on iPad)
#        widgets add 0,2,7          add these gallery pages, in order, to Home Screen page 1 (each lands on top)
#        widgets home [pages]       capture the first Home Screen pages (default 3): home_p1 …
#        widgets remove [pages]     remove every widget from the first Home Screen pages (default 3)
#        widgets tap <page> '<label>|<label>#1'
#                                   tap widget controls by accessibility label on Home Screen page <page>
#                                   (#n = n-th match, 0-based); tap_0_before, then tap_<n> after each tap
#             e.g. widgets tap 2 '下个月|上个月|回到本月'   (album: 下一段回忆, shelf: 下一组书)
#             '@0.5,0.3' taps that point of the screen (fractions); '~home' goes back to the Home Screen page
#             (On the simulator a tapped widget is often drawn anew only at the next tap: a capture can show the
#             previous step's page. A later `widgets home` run shows the settled state.)
#        widgets look <name>        switch the Home Screen look (Edit → Customize): 色调 (tinted), 透明, 默认 …
#        Gallery page order, iPhone: 0 月历 M, 1 月历 L, 2 相册书 M, 3 相册书 L, 4 那年今日 S, 5 M, 6 L,
#        7 书架 S, 8 书架 M, 9 书架 L. iPad adds 月历 XL after 1 and 那年今日 XL after 那年今日 L.
#             e.g. ios/scripts/sim.sh ipad widgets add 9,5,10,3,11,1,8,2   (one of each family, XL on top)
#        Without photo access the gallery previews show the bundled sample photos and placed widgets a blank page.
#        Launch the app once first (e.g. `run -demo 1`) so the App Group snapshot exists.
#        After reinstalling, a widget extension process from the old build can keep serving old code:
#        `pkill -f "CoreSimulator/Devices/<UDID>/.*FliPhotoWidget.appex"` (only that device's process).
#        Widget taps land a few seconds after the page appears; the step waits FP_WIDGET_WAIT (default 3) s
#        after each tap.
#
# Language override (pass as app launch arguments):
#   ios/scripts/sim.sh launch -AppleLanguages '(zh-Hans)' -demo 1 -screen book -page 8
#   ios/scripts/sim.sh launch -AppleLanguages '(en)' -demo 1 -screen book -page 8
#
# Environment:
#   FP_SIM_DEVICE   simulator name or UDID (overrides automatic selection)
#   FP_SIM_FAMILY   iphone | ipad (default: iphone; ipad prefers iPad Pro)
#   FP_SHOT_DELAY   seconds between launch and the automatic screenshot (default 3; 0 = none)
#   FP_CONFIG       Debug | Release (default Debug)
#
# Device selection priority:
#   1. FP_SIM_DEVICE (exact UDID or name match)
#   2. Already-booted simulator matching FP_SIM_FAMILY
#   3. Simulator matching FP_SIM_FAMILY on the newest installed iOS runtime
#
# Nothing is downloaded: if no simulator runtime is installed, `run` stops and says so
# (install one in Xcode › Settings › Components yourself).
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IOS="$(cd "$HERE/.." && pwd)"
PROJECT="$IOS/FliPhoto.xcodeproj"
DERIVED="$IOS/build/DerivedData"
SHOTS="$IOS/.shots"
BUNDLE_ID="app.fliphoto"
CONFIG="${FP_CONFIG:-Debug}"
APP="$DERIVED/Build/Products/$CONFIG-iphonesimulator/FliPhoto.app"

die() { echo "sim.sh: $*" >&2; exit 1; }

build() {
  xcodebuild -project "$PROJECT" -scheme FliPhoto -sdk iphonesimulator -configuration "$CONFIG" \
    -derivedDataPath "$DERIVED" build \
    | grep -E "error:|warning:|BUILD (SUCCEEDED|FAILED)" || true
  [[ -d "$APP" ]] || die "build failed (no $APP)"
}

device() {
  local json
  json="$(xcrun simctl list devices available -j)"
  local id
  id="$(FP_SIM_DEVICE="${FP_SIM_DEVICE:-}" FP_SIM_FAMILY="${FP_SIM_FAMILY:-iphone}" python3 -c '
import json, os, re, sys

data = json.load(sys.stdin)
wanted = os.environ.get("FP_SIM_DEVICE", "").strip()
family = os.environ.get("FP_SIM_FAMILY", "iphone").strip().lower()

def runtime_version(rt):
    m = re.search(r"iOS-(\d+)(?:-(\d+))?(?:-(\d+))?", rt)
    if not m:
        return ()
    return tuple(int(x) for x in m.groups() if x is not None)

def model_rank(name):
    nums = [int(n) for n in re.findall(r"\d+", name)]
    pro = 1 if "Pro" in name else 0
    return (pro, nums, name)

candidates = []
for rt, devs in data.get("devices", {}).items():
    ver = runtime_version(rt)
    if not ver:
        continue
    for d in devs:
        if not d.get("isAvailable", True):
            continue
        candidates.append((d, ver))

if wanted:
    exact = [(d, v) for d, v in candidates if d.get("udid") == wanted or d.get("name") == wanted]
    matches = exact or [(d, v) for d, v in candidates if wanted.lower() in d.get("name", "").lower() or wanted.lower() in d.get("udid", "").lower()]
    if matches:
        matches.sort(key=lambda item: (item[0].get("state") == "Booted", item[1], model_rank(item[0].get("name", ""))), reverse=True)
        print(matches[0][0]["udid"])
    sys.exit(0)

if family == "ipad":
    pro = [(d, v) for d, v in candidates if "iPad Pro" in d.get("name", "")]
    pool = pro or [(d, v) for d, v in candidates if "iPad" in d.get("name", "")]
else:
    pool = [(d, v) for d, v in candidates if "iPhone" in d.get("name", "")]

if not pool:
    sys.exit(0)

booted = [(d, v) for d, v in pool if d.get("state") == "Booted"]
chosen_pool = booted or pool
chosen_pool.sort(key=lambda item: (item[1], model_rank(item[0].get("name", ""))), reverse=True)
print(chosen_pool[0][0]["udid"])
' <<<"$json")"

  if [[ -z "$id" ]]; then
    if [[ -n "${FP_SIM_DEVICE:-}" ]]; then
      die "no available simulator matches '$FP_SIM_DEVICE' (see: sim.sh devices)"
    fi
    if ! xcrun simctl list runtimes | grep -q iOS; then
      die "no iOS simulator runtime is installed. Install one in Xcode › Settings › Components, then rerun."
    fi
    die "no ${FP_SIM_FAMILY:-iphone} simulator exists. Create one in Xcode › Window › Devices and Simulators, or set FP_SIM_DEVICE."
  fi
  echo "$id"
}

boot() {
  local id="$1"
  xcrun simctl bootstatus "$id" -b >/dev/null
  open -a Simulator --args -CurrentDeviceUDID "$id" >/dev/null 2>&1 || true
}

launch() {
  local id; id="$(device)"
  boot "$id"
  xcrun simctl launch --terminate-running-process "$id" "$BUNDLE_ID" "$@"
  local delay="${FP_SHOT_DELAY:-3}"
  if [[ "$delay" != "0" ]]; then
    sleep "$delay"
    shot "launch_$(date +%H%M%S)"
  fi
}

shot() {
  local name="${1:?name}"
  local id; id="$(device)"
  mkdir -p "$SHOTS"
  xcrun simctl io "$id" screenshot --type=png "$SHOTS/$name.png" >/dev/null
  echo "$SHOTS/$name.png"
}

record() {
  local name="${1:?name}" seconds="${2:?seconds}"
  local id; id="$(device)"
  mkdir -p "$SHOTS"
  xcrun simctl io "$id" recordVideo --codec=h264 --force "$SHOTS/$name.mov" &
  local pid=$!
  sleep "$seconds"
  kill -INT "$pid"
  wait "$pid" 2>/dev/null || true
  echo "$SHOTS/$name.mov"
}

uitest() {
  local id; id="$(device)"
  boot "$id"
  local stamp; stamp="$(date +%Y%m%d-%H%M%S)"
  local result_dir="$IOS/build/uitest"
  local result="$result_dir/$stamp.xcresult"
  local out_shots="$SHOTS/uitest"
  mkdir -p "$result_dir"
  rm -rf "$result"

  local -a only_args=()
  if [[ $# -eq 0 ]]; then
    only_args+=("-only-testing:FliPhotoUITests")
  else
    local spec
    for spec in "$@"; do
      if [[ "$spec" == FliPhotoUITests/* ]]; then
        only_args+=("-only-testing:$spec")
      elif [[ "$spec" == */* ]]; then
        only_args+=("-only-testing:FliPhotoUITests/$spec")
      elif [[ "$spec" == test* ]]; then
        only_args+=("-only-testing:FliPhotoUITests/FliPhotoUITests/$spec")
      else
        only_args+=("-only-testing:FliPhotoUITests/$spec")
      fi
    done
  fi

  local rc=0
  xcodebuild -project "$PROJECT" -scheme FliPhoto \
    -destination "platform=iOS Simulator,id=$id" \
    -configuration "$CONFIG" \
    -derivedDataPath "$DERIVED" \
    -resultBundlePath "$result" \
    "${only_args[@]}" \
    test || rc=$?

  if [[ -d "$result" ]]; then
    rm -rf "$out_shots"
    mkdir -p "$out_shots"
    xcrun xcresulttool export attachments --path "$result" --output-path "$out_shots" >/dev/null 2>&1 || true

    echo ""
    echo "Result bundle: $result"
    echo "Screenshots:   $out_shots"
    echo ""
    xcrun xcresulttool get test-results tests --path "$result" 2>/dev/null | python3 -c '
import json, sys

raw = sys.stdin.read().strip()
if not raw:
    sys.exit(0)
data = json.loads(raw)

def walk(nodes, suite=""):
    for node in nodes:
        ntype = node.get("nodeType", "")
        name = node.get("name", "")
        if ntype == "Test Suite":
            walk(node.get("children", []), name)
        elif ntype == "Test Case":
            res = node.get("result", "unknown")
            tag = {"Passed": "PASS", "Failed": "FAIL", "Skipped": "SKIP"}.get(res, res.upper())
            dur = node.get("duration", "")
            ident = node.get("nodeIdentifier") or (f"{suite}/{name}" if suite else name)
            suffix = f" ({dur})" if dur else ""
            print(f"{tag:4s}  {ident}{suffix}")
        else:
            walk(node.get("children", []), suite)

walk(data.get("testNodes", []))
' || true
  fi

  return "$rc"
}

widgets() {
  local step="${1:-}" arg="${2:-}" test
  case "$step" in
    gallery) test=testCaptureGallery ;;
    add) test=testAddWidgets; export TEST_RUNNER_FP_WIDGET_ADD="${arg:-0}" ;;
    home) test=testCaptureHome; export TEST_RUNNER_FP_WIDGET_PAGES="${arg:-3}" ;;
    remove) test=testRemoveWidgets; export TEST_RUNNER_FP_WIDGET_PAGES="${arg:-3}" ;;
    tap) test=testTapWidget; export TEST_RUNNER_FP_WIDGET_PAGE="${arg:-1}" TEST_RUNNER_FP_WIDGET_TAP="${3:-}" ;;
    look) test=testHomeLook; export TEST_RUNNER_FP_WIDGET_LOOK="${arg:-默认}" ;;
    *) die "widgets: unknown step '$step' (gallery | add <pages> | home [n] | remove [n] | tap <page> <labels> | look <name>)" ;;
  esac
  export TEST_RUNNER_FP_WIDGET_GALLERY=1
  [[ -n "${FP_WIDGET_WAIT:-}" ]] && export TEST_RUNNER_FP_WIDGET_WAIT="$FP_WIDGET_WAIT"
  [[ -n "${FP_WIDGET_TAG:-}" ]] && export TEST_RUNNER_FP_WIDGET_TAG="$FP_WIDGET_TAG"
  local id; id="$(device)"
  boot "$id"
  local result="$IOS/build/uitest/widgets-$(date +%Y%m%d-%H%M%S).xcresult"
  local out="$SHOTS/widgets" raw
  mkdir -p "$IOS/build/uitest" "$out"
  local rc=0
  xcodebuild -project "$PROJECT" -scheme FliPhoto -destination "platform=iOS Simulator,id=$id" \
    -configuration "$CONFIG" -derivedDataPath "$DERIVED" -resultBundlePath "$result" \
    "-only-testing:FliPhotoUITests/WidgetGalleryUITests/$test" test \
    | grep -E "error:|Test Case .*(passed|failed|skipped)|BUILD FAILED" || true
  [[ -d "$result" ]] || die "widgets: no result bundle (build failed?)"
  raw="$(mktemp -d)"
  xcrun xcresulttool export attachments --path "$result" --output-path "$raw" >/dev/null 2>&1 || true
  python3 - "$raw" "$out" <<'PY'
import json, os, re, shutil, sys
raw, out = sys.argv[1], sys.argv[2]
manifest = os.path.join(raw, "manifest.json")
for test in (json.load(open(manifest)) if os.path.exists(manifest) else []):
    for item in test.get("attachments", []):
        src = os.path.join(raw, item["exportedFileName"])
        name = item.get("suggestedHumanReadableName", item["exportedFileName"])
        base = re.sub(r"_\d+_[0-9A-Fa-f-]{36}$", "", os.path.splitext(name)[0])
        dst = os.path.join(out, base + os.path.splitext(item["exportedFileName"])[1])
        if os.path.exists(src):
            shutil.move(src, dst)
            print(dst)
PY
  rm -rf "$raw"
  xcrun xcresulttool get test-results tests --path "$result" 2>/dev/null \
    | grep -q '"result" : "Failed"' && rc=1
  return "$rc"
}

cmd="${1:-help}"
shift || true
if [[ "$cmd" == "ipad" ]]; then
  export FP_SIM_FAMILY="ipad"
  cmd="${1:-help}"
  shift || true
fi

case "$cmd" in
  build) build ;;
  run)
    build
    id="$(device)"
    boot "$id"
    xcrun simctl install "$id" "$APP"
    launch "$@"
    ;;
  launch) launch "$@" ;;
  shot) shot "$@" ;;
  record) record "$@" ;;
  log)
    id="$(device)"
    xcrun simctl spawn "$id" log show --style compact --last "${1:-2}m" --predicate 'subsystem == "app.fliphoto"'
    ;;
  test) (cd "$IOS/Packages/FliPhotoKit" && swift test) ;;
  uitest) uitest "$@" ;;
  widgets) widgets "$@" ;;
  devices) xcrun simctl list devices available ;;
  *) awk 'NR > 1 && !/^#/ { exit } NR > 1' "$0" ;;
esac
