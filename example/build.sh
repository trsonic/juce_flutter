#!/usr/bin/env bash
#
# build.sh — Build, embed Flutter, and run the example plugin.
#
# Usage:
#   ./build.sh build                # Build only (default)
#   ./build.sh run standalone       # Build + run standalone
#   ./build.sh run reaper           # Build + install VST3 + launch REAPER
#   ./build.sh install              # Build + install VST3
#   ./build.sh clean                # Clean build directory
#
set -euo pipefail
cd "$(dirname "$0")"

# ── Config ────────────────────────────────────────────────────────────────────

BUILD_DIR="build"
BUILD_TYPE="Release"
JOBS=$(sysctl -n hw.ncpu 2>/dev/null || echo 8)

# Flutter UI source — build from flutter_ui/ if it exists, otherwise use
# the juce-flutter-plugin's flutter_ui build.
FLUTTER_UI_PROJECT=""
FLUTTER_UI_APP=""

if [ -d "flutter_ui" ]; then
    FLUTTER_UI_PROJECT="flutter_ui"
elif [ -d "../../juce-flutter-plugin/flutter_ui" ]; then
    FLUTTER_UI_PROJECT="../../juce-flutter-plugin/flutter_ui"
fi

# FlutterMacOS.framework — check FLUTTER_ENGINE_PATH, FLUTTER_ROOT, common locations
FLUTTER_FW="${FLUTTER_ENGINE_PATH:-}"
if [ -z "$FLUTTER_FW" ]; then
    for root in \
        "${FLUTTER_ROOT:-}" \
        "/opt/homebrew/share/flutter" \
        "$HOME/flutter" \
        "$HOME/development/flutter"; do
        candidate="$root/bin/cache/artifacts/engine/darwin-x64-release/FlutterMacOS.xcframework/macos-arm64_x86_64/FlutterMacOS.framework"
        if [ -d "$candidate" ]; then
            FLUTTER_FW="$candidate"
            break
        fi
    done
fi

if [ -z "$FLUTTER_FW" ] || [ ! -d "$FLUTTER_FW" ]; then
    echo "❌ FlutterMacOS.framework not found. Set FLUTTER_ENGINE_PATH or FLUTTER_ROOT."
    exit 1
fi

# ── Helpers ───────────────────────────────────────────────────────────────────

log() { echo "▸ $*"; }

build_flutter_ui() {
    if [ -z "$FLUTTER_UI_PROJECT" ]; then
        echo "❌ No flutter_ui project found. Provide a Flutter macOS app to embed."
        exit 1
    fi

    log "Building Flutter UI ($FLUTTER_UI_PROJECT)..."
    pushd "$FLUTTER_UI_PROJECT" > /dev/null
    flutter build macos --release 2>&1 | tail -3
    popd > /dev/null

    # Find the built .app
    local build_products="$FLUTTER_UI_PROJECT/build/macos/Build/Products/Release"
    FLUTTER_UI_APP=$(find "$build_products" -maxdepth 1 -name "*.app" | head -1)

    if [ -z "$FLUTTER_UI_APP" ] || [ ! -d "$FLUTTER_UI_APP" ]; then
        echo "❌ Flutter build failed — no .app found in $build_products"
        exit 1
    fi
    log "Flutter UI: $FLUTTER_UI_APP"
}

build_plugin() {
    log "Configuring CMake..."
    cmake -B "$BUILD_DIR" -DCMAKE_BUILD_TYPE="$BUILD_TYPE" \
        -DFLUTTER_ENGINE_PATH="$FLUTTER_FW" 2>&1 | tail -3

    log "Building (${JOBS} jobs)..."
    cmake --build "$BUILD_DIR" -j"$JOBS" 2>&1 | grep -E "Linking|Built target|error:" || true

    # Check build succeeded
    if [ ! -d "$BUILD_DIR/FlutterPluginExample_artefacts" ]; then
        echo "❌ Build failed"
        exit 1
    fi
    log "Build OK"
}

embed_flutter() {
    local bundle="$1"
    local bundle_type="$2"  # "app" or "vst3"

    mkdir -p "$bundle/Contents/Frameworks"

    # Copy frameworks
    rm -rf "$bundle/Contents/Frameworks/FlutterMacOS.framework"
    rm -rf "$bundle/Contents/Frameworks/App.framework"
    cp -a "$FLUTTER_FW" "$bundle/Contents/Frameworks/"
    cp -a "$FLUTTER_UI_APP/Contents/Frameworks/App.framework" "$bundle/Contents/Frameworks/"

    # Copy flutter_assets
    rm -rf "$bundle/Contents/Resources/flutter_assets"
    cp -a "$FLUTTER_UI_APP/Contents/Frameworks/App.framework/Versions/A/Resources/flutter_assets" \
        "$bundle/Contents/Resources/" 2>/dev/null || \
    cp -a "$FLUTTER_UI_APP/Contents/Frameworks/App.framework/Resources/flutter_assets" \
        "$bundle/Contents/Resources/"

    # Codesign
    codesign --deep --force --sign - "$bundle" 2>/dev/null
    log "Embedded Flutter in $bundle_type: $(basename "$bundle")"
}

# ── Main ──────────────────────────────────────────────────────────────────────

ACTION="${1:-build}"
RUN_TARGET="${2:-}"

do_build() {
    STANDALONE="$BUILD_DIR/FlutterPluginExample_artefacts/$BUILD_TYPE/Standalone/Flutter Plugin Example.app"
    VST3="$BUILD_DIR/FlutterPluginExample_artefacts/$BUILD_TYPE/VST3/Flutter Plugin Example.vst3"

    # Check if we already have a Flutter UI app built
    if [ -n "$FLUTTER_UI_PROJECT" ]; then
        local_app="$FLUTTER_UI_PROJECT/build/macos/Build/Products/Release"
        FLUTTER_UI_APP=$(find "$local_app" -maxdepth 1 -name "*.app" 2>/dev/null | head -1 || true)
    fi

    # Always rebuild Flutter UI to pick up Dart changes.
    build_flutter_ui

    # Build C++ plugin
    build_plugin

    # Embed Flutter into Standalone
    if [ -d "$STANDALONE" ]; then
        embed_flutter "$STANDALONE" "standalone"
    fi

    # Embed Flutter into VST3
    if [ -d "$VST3" ]; then
        embed_flutter "$VST3" "vst3"
    fi
}

install_vst3() {
    VST3_DEST="$HOME/Library/Audio/Plug-Ins/VST3/Flutter Plugin Example.vst3"
    rm -rf "$VST3_DEST"
    cp -a "$VST3" "$VST3_DEST"
    codesign --deep --force --sign - "$VST3_DEST" 2>/dev/null
    log "VST3 installed to ~/Library/Audio/Plug-Ins/VST3/"
}

case "$ACTION" in
    clean)
        log "Cleaning..."
        rm -rf "$BUILD_DIR"
        log "Done"
        ;;

    build)
        do_build
        log "✅ Done"
        ;;

    run)
        do_build
        case "$RUN_TARGET" in
            standalone)
                log "Launching standalone..."
                open "$STANDALONE"
                ;;
            reaper)
                install_vst3
                sed -i '' '/Flutter Plugin/d' \
                    "$HOME/Library/Application Support/REAPER/reaper-vstplugins_arm64.ini" 2>/dev/null || true
                log "Launching REAPER..."
                open /Applications/REAPER.app
                ;;
            *)
                echo "Usage: $0 run [standalone|reaper]"
                exit 1
                ;;
        esac
        log "✅ Done"
        ;;

    install)
        do_build
        install_vst3
        log "✅ Done"
        ;;

    *)
        echo "Usage: $0 [build|run|install|clean]"
        echo "  build                Build only (default)"
        echo "  run standalone       Build + run standalone app"
        echo "  run reaper           Build + install VST3 + launch REAPER"
        echo "  install              Build + install VST3"
        echo "  clean                Clean build directory"
        exit 1
        ;;
esac
