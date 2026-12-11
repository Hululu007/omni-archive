#!/usr/bin/env bash
set -euo pipefail
export PATH="$HOME/development/flutter/bin:$PATH"
cd "$(dirname "$0")/.."
echo "Building OPEN-SOURCE CLEAN Web bundle (zero preloaded sources)..."
flutter build web --release --dart-define=OSS_CLEAN_BUILD=true
