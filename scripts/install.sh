#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

if [[ ! -d "dist/MacPDF.app" ]]; then
    echo "dist/MacPDF.app not found; building first..."
    ./scripts/build_app.sh
fi

TARGET="/Applications/MacPDF.app"
if rm -rf "$TARGET" 2>/dev/null && ditto dist/MacPDF.app "$TARGET" 2>/dev/null; then
    INSTALLED="$TARGET"
else
    mkdir -p "$HOME/Applications"
    INSTALLED="$HOME/Applications/MacPDF.app"
    rm -rf "$INSTALLED"
    ditto dist/MacPDF.app "$INSTALLED"
fi

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [[ -x "$LSREGISTER" ]]; then
    "$LSREGISTER" -f "$INSTALLED" || true
fi

echo "Installed MacPDF to: $INSTALLED"
