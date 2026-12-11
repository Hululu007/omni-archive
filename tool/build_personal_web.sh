#!/usr/bin/env bash
set -euo pipefail
export PATH="$HOME/development/flutter/bin:$PATH"
cd "$(dirname "$0")/.."
echo "Building PERSONAL preloaded Web bundle (reads gitignored assets/sources/personal_bundle.json)..."
flutter build web --release --dart-define=PRELOAD_PERSONAL_SOURCES=true
