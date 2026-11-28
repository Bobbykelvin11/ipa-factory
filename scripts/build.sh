#!/usr/bin/env bash
# Compiles an unsigned Release build for real iPhones and writes APP_PATH to $GITHUB_ENV.
# Env: TYPE, WORKDIR, APP_DIR, CONTAINER (optional), SCHEME (optional), LOG
set -uo pipefail
cd "$APP_DIR/$WORKDIR"
DD="$RUNNER_TEMP/dd"
LOG="${LOG:-$GITHUB_WORKSPACE/build.log}"
touch "$LOG"

found_app() { echo "APP_PATH=$1" >> "$GITHUB_ENV"; echo "✅ Built $1"; exit 0; }
fail() { echo "BUILD_ERROR=$1" >> "$GITHUB_ENV"; echo "::error title=Build failed::$1"; exit 1; }

if [[ "$TYPE" == flutter || "$TYPE" == flutterNoIOS ]]; then
  flutter build ios --release --no-codesign 2>&1 | tee -a "$LOG"
  RC=${PIPESTATUS[0]}
  if [ "$RC" -ne 0 ] && grep -q "pub-cache/hosted" "$LOG"; then
    # Old apps often pin packages that no longer compile with today's Flutter: try newer package versions once.
    echo "::warning::Build failed inside a package – retrying after 'flutter pub upgrade --major-versions'"
    flutter pub upgrade --major-versions 2>&1 | tee -a "$LOG"
    flutter build ios --release --no-codesign 2>&1 | tee -a "$LOG"
    RC=${PIPESTATUS[0]}
  fi
  [ "$RC" -eq 0 ] || fail "flutter build ios failed – see the log excerpt below."
  APP=$(ls -d build/ios/iphoneos/*.app 2>/dev/null | head -1)
  [ -n "$APP" ] && found_app "$PWD/$APP"
  fail "Flutter finished but no .app was produced."
fi

# ---- Xcode-based builds -------------------------------------------------------
ARGS=()
if [ "$TYPE" = swiftPlaygroundsApp ]; then
  : # xcodebuild works directly inside a .swiftpm folder
elif [ -n "${CONTAINER:-}" ]; then
  case "$CONTAINER" in
    *.xcworkspace) ARGS=(-workspace "$CONTAINER") ;;
    *.xcodeproj)   ARGS=(-project "$CONTAINER") ;;
  esac
else
  WS=$(ls -d *.xcworkspace 2>/dev/null | head -1); PJ=$(ls -d *.xcodeproj 2>/dev/null | head -1)
  if [ -n "$WS" ]; then ARGS=(-workspace "$WS"); elif [ -n "$PJ" ]; then ARGS=(-project "$PJ"); else fail "No Xcode project found in $WORKDIR."; fi
fi
echo "Container: ${ARGS[*]:-(swift package)}"

if [ -z "${SCHEME:-}" ]; then
  xcodebuild -list -json "${ARGS[@]}" > "$RUNNER_TEMP/list.json" 2>>"$LOG" || true
  SCHEME=$(python3 - "$RUNNER_TEMP/list.json" "${CONTAINER:-}" <<'PY'
import json, os, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    sys.exit(0)
info = d.get("workspace") or d.get("project") or {}
schemes = info.get("schemes") or []
targets = (d.get("project") or {}).get("targets") or []
base = os.path.splitext(os.path.basename(sys.argv[2] or ""))[0] or info.get("name", "")
bad = ("Tests", "Test", "Pods", "Widget", "Extension", "Intents", "Watch", "macOS", "tvOS", "Framework", "Kit", "Core", "Share", "Notification", "Clip", "Preview", "Mac")
def ok(s): return not any(b.lower() in s.lower() for b in bad) and not s.startswith("Pods-")
order = [s for s in schemes if s == base] + [s for s in schemes if s.lower() == base.lower()] \
      + [s for s in schemes if ok(s) and "ios" in s.lower()] + [s for s in schemes if ok(s)] + [s for s in schemes if "Tests" not in s] + schemes
print(order[0] if order else "")
PY
)
fi
[ -n "$SCHEME" ] || fail "Couldn't pick a scheme. Run the build again and type the scheme name."
echo "SCHEME_USED=$SCHEME" >> "$GITHUB_ENV"
echo "Scheme: $SCHEME"

run_build() {   # $1 = configuration, rest = extra build settings
  set -o pipefail
  local cfg="$1"; shift
  xcodebuild build "${ARGS[@]}" -scheme "$SCHEME" -configuration "$cfg" "$@" \
    -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath "$DD" \
    -skipPackagePluginValidation -skipMacroValidation \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" EXPANDED_CODE_SIGN_IDENTITY="" \
    DEVELOPMENT_TEAM="" PROVISIONING_PROFILE_SPECIFIER="" ONLY_ACTIVE_ARCH=NO COMPILER_INDEX_STORE_ENABLE=NO \
    2>&1 | tee -a "$LOG" | grep --line-buffered -E "error:|BUILD (SUCCEEDED|FAILED)|^\*\* "
  return "${PIPESTATUS[0]}"
}

CONFIG=Release
run_build Release; RC=$?
if [ $RC -ne 0 ] && ! grep -q "BUILD FAILED" "$LOG" && grep -q "configuration.*Release.*not" "$LOG"; then
  CONFIG=Debug; run_build Debug; RC=$?
fi
if [ $RC -ne 0 ] && grep -qE "Build input file cannot be found: .*Info\.plist" "$LOG"; then
  echo "::warning::The repo is missing its Info.plist – retrying with a generated one"
  run_build "$CONFIG" GENERATE_INFOPLIST_FILE=YES INFOPLIST_FILE= ; RC=$?
fi
[ $RC -eq 0 ] || fail "xcodebuild failed for scheme $SCHEME – see the log excerpt below."

PRODUCTS="$DD/Build/Products/$CONFIG-iphoneos"
APP=""
for c in "$PRODUCTS/$SCHEME.app" ; do [ -d "$c" ] && APP="$c"; done
if [ -z "$APP" ]; then
  # biggest top-level .app (the main app, not a helper)
  APP=$(find "$PRODUCTS" -maxdepth 1 -name "*.app" -type d -exec du -sk {} + 2>/dev/null | sort -rn | head -1 | cut -f2-)
fi
if [ -z "$APP" ]; then
  APP=$(find "$DD/Build/Products" -path "*iphoneos*" -name "*.app" -type d -not -path "*/PlugIns/*" -not -path "*/Watch/*" | head -1)
fi
[ -n "$APP" ] && found_app "$APP"
fail "Build succeeded but no iPhone .app was found (scheme $SCHEME may not be an app)."
