#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

# Inherit macOS System Preferences HTTP proxy for Gradle Daemon JVM when active
if [[ "$(uname -s)" == "Darwin" ]]; then
  PROXY_INFO="$(scutil --proxy 2>/dev/null || true)"
  HTTP_ON="$(echo "$PROXY_INFO" | awk '/HTTPEnable/{print $3; exit}')"
  HTTP_HOST="$(echo "$PROXY_INFO" | awk '/HTTPProxy/{print $3; exit}')"
  HTTP_PORT="$(echo "$PROXY_INFO" | awk '/HTTPPort/{print $3; exit}')"
  if [[ "$HTTP_ON" == "1" && -n "$HTTP_HOST" && -n "$HTTP_PORT" ]]; then
    PROXY_FLAGS="-Dhttp.proxyHost=${HTTP_HOST} -Dhttp.proxyPort=${HTTP_PORT} -Dhttps.proxyHost=${HTTP_HOST} -Dhttps.proxyPort=${HTTP_PORT}"
    export JAVA_TOOL_OPTIONS="${JAVA_TOOL_OPTIONS:-} ${PROXY_FLAGS}"
    export GRADLE_OPTS="${GRADLE_OPTS:-} ${PROXY_FLAGS}"
    export HTTP_PROXY="http://${HTTP_HOST}:${HTTP_PORT}"
    export HTTPS_PROXY="http://${HTTP_HOST}:${HTTP_PORT}"
  fi
fi

echo "Building standalone Android APK (clean state — users import their own sources)..."
flutter build apk --release --dart-define=OSS_CLEAN_BUILD=true "$@"

APK="build/app/outputs/flutter-apk/app-release.apk"
if [[ -f "$APK" ]]; then
  echo "✓ APK ready: $(pwd)/$APK ($(du -h "$APK" | awk '{print $1}'))"
fi
