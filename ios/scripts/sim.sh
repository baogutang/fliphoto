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
  devices) xcrun simctl list devices available ;;
  *) sed -n '2,39p' "$0" ;;
esac
