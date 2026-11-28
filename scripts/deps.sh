#!/usr/bin/env bash
# Installs whatever the detected project needs before compiling.
# Env: TYPE, WORKDIR (relative to $APP_DIR), APP_DIR. Writes CONTAINER to $GITHUB_ENV when it changes.
set -euo pipefail
cd "$APP_DIR/$WORKDIR"
log() { echo "▶ $*"; }
pods() {   # $1 = dir with Podfile
  [ -f "$1/Podfile" ] || return 0
  log "CocoaPods install in $1"
  ( cd "$1"
    if [ -f Gemfile ] && grep -qi cocoapods Gemfile; then
      bundle config set --local path vendor/bundle >/dev/null 2>&1 || true
      (bundle install --quiet && bundle exec pod install --repo-update) || pod install --repo-update
    else
      pod install --repo-update || pod install
    fi )
}
node_deps() {
  if [ -f yarn.lock ]; then corepack enable || true; log "yarn install"; yarn install --network-timeout 600000 || yarn install --ignore-engines
  elif [ -f pnpm-lock.yaml ]; then corepack enable || true; log "pnpm install"; pnpm install --frozen-lockfile || pnpm install
  elif [ -f bun.lockb ] || [ -f bun.lock ]; then curl -fsSL https://bun.sh/install | bash; export PATH="$HOME/.bun/bin:$PATH"; bun install
  elif [ -f package-lock.json ]; then log "npm ci"; npm ci || npm install --legacy-peer-deps
  else log "npm install"; npm install --legacy-peer-deps; fi
}

case "$TYPE" in
  flutter|flutterNoIOS)
    if [ ! -d ios ]; then
      log "No ios/ folder – generating one with flutter create (experimental)"
      flutter create --platforms=ios --org com.ipafactory . >/dev/null
    fi
    flutter pub get
    ;;
  reactNative|expo)
    node_deps
    if [ ! -d ios ]; then
      log "Generating the iOS project with expo prebuild (experimental)"
      CI=1 npx --yes expo prebuild --platform ios --no-install
    fi
    pods ios
    WS=$(ls -d ios/*.xcworkspace 2>/dev/null | head -1 || true)
    PJ=$(ls -d ios/*.xcodeproj 2>/dev/null | head -1 || true)
    echo "CONTAINER=${WS:-$PJ}" >> "$GITHUB_ENV"
    ;;
  xcodegen)
    brew install xcodegen >/dev/null 2>&1 || brew upgrade xcodegen || true
    SPEC=project.yml; [ -f project.yml ] || SPEC=project.yaml
    log "xcodegen generate --spec $SPEC"
    xcodegen generate --spec "$SPEC"
    pods .
    WS=$(ls -d *.xcworkspace 2>/dev/null | head -1 || true)
    PJ=$(ls -d *.xcodeproj 2>/dev/null | head -1 || true)
    echo "CONTAINER=${WS:-$PJ}" >> "$GITHUB_ENV"
    ;;
  xcodeWorkspace|xcodeProject)
    pods .
    if [ "$TYPE" = xcodeProject ] && [ -f Podfile ]; then
      WS=$(ls -d *.xcworkspace 2>/dev/null | head -1 || true)
      [ -n "$WS" ] && echo "CONTAINER=$WS" >> "$GITHUB_ENV"
    fi
    if [ -f Cartfile ]; then
      log "Carthage bootstrap"
      brew install carthage >/dev/null 2>&1 || true
      carthage bootstrap --platform iOS --use-xcframeworks --cache-builds || echo "::warning::Carthage failed; continuing"
    fi
    if [ -f Mintfile ]; then brew install mint >/dev/null 2>&1 && mint bootstrap || true; fi
    if [ -f package.json ] && grep -q '"scripts"' package.json && [ ! -d node_modules ] && grep -qE 'capacitor|cordova' package.json; then
      node_deps; (npm run build || true); (npx cap sync ios || true)
    fi
    ;;
  swiftPlaygroundsApp) : ;;
  *) echo "::error::Unknown project type $TYPE"; exit 1 ;;
esac
