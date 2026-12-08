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
#   ios/scripts/sim.sh shot <name>                   screenshot → ios/.shots/<name>.png
#   ios/scripts/sim.sh record <name> <seconds>       screen recording → ios/.shots/<name>.mov
#   ios/scripts/sim.sh log [minutes]                 the app's log lines (subsystem app.fliphoto)
#   ios/scripts/sim.sh test                          swift test of FliPhotoKit (macOS)
#   ios/scripts/sim.sh devices                       simulators that can be used
#
# Environment:
#   FP_SIM_DEVICE   simulator name or UDID (default: first available iPhone)
#   FP_SHOT_DELAY   seconds between launch and the automatic screenshot (default 3; 0 = none)
#   FP_CONFIG       Debug | Release (default Debug)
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
    -derivedDataPath "$DERIVED" CODE_SIGNING_ALLOWED=NO build \
    | grep -E "error:|warning:|BUILD (SUCCEEDED|FAILED)" || true
  [[ -d "$APP" ]] || die "build failed (no $APP)"
}

device() {
  if [[ -n "${FP_SIM_DEVICE:-}" ]]; then
    local id
    id="$(xcrun simctl list devices available | grep -F "${FP_SIM_DEVICE}" | head -1 | grep -oE '[0-9A-F-]{36}' || true)"
    [[ -n "$id" ]] || die "no available simulator matches '$FP_SIM_DEVICE' (see: sim.sh devices)"
    echo "$id"
    return
  fi
  local id
  id="$(xcrun simctl list devices available | grep -E 'iPhone' | head -1 | grep -oE '[0-9A-F-]{36}' || true)"
  if [[ -z "$id" ]]; then
    if ! xcrun simctl list runtimes | grep -q iOS; then
      die "no iOS simulator runtime is installed. Install one in Xcode › Settings › Components, then rerun."
    fi
    die "no iPhone simulator exists. Create one in Xcode › Window › Devices and Simulators, or set FP_SIM_DEVICE."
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

cmd="${1:-help}"
shift || true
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
  devices) xcrun simctl list devices available ;;
  *) sed -n '2,20p' "$0" ;;
esac
