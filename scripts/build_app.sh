#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
BUNDLE_ID="local.antigravity.AgentScreen"
APP_DIR="$ROOT/dist/AgentScreen.app"
CHECK_ONLY=0
RESET_TCC=0

while [ "$#" -gt 0 ]; do
    case "$1" in
        --check)
            CHECK_ONLY=1
            shift
            ;;
        --reset-tcc)
            RESET_TCC=1
            shift
            ;;
        --out)
            if [ "$#" -lt 2 ]; then
                echo "Error: --out requires a path argument" >&2
                exit 1
            fi
            APP_DIR="$2"
            shift 2
            ;;
        *)
            echo "Error: unknown argument '$1'" >&2
            exit 1
            ;;
    esac
done

CONTENTS="$APP_DIR/Contents"
MACOS="$CONTENTS/MacOS"

SWIFT_FILES=()
while IFS= read -r file; do
    SWIFT_FILES+=("$file")
done < <(find "$ROOT/Sources/AgentScreen" -type f -name '*.swift' | sort)

if [ "${#SWIFT_FILES[@]}" -eq 0 ]; then
    echo "Error: no Swift source files found under $ROOT/Sources/AgentScreen" >&2
    exit 1
fi

compile_binary() {
    local output_path="$1"
    swiftc -O -parse-as-library \
        -target arm64-apple-macosx14.0 \
        -framework AppKit \
        -framework SwiftUI \
        -framework CoreGraphics \
        -framework CoreMedia \
        -framework QuartzCore \
        -framework IOSurface \
        -framework ScreenCaptureKit \
        -framework ApplicationServices \
        "${SWIFT_FILES[@]}" \
        -o "$output_path"
}

if [ "$CHECK_ONLY" -eq 1 ]; then
    TMP_BIN="$(mktemp -t agentscreen-check)"
    trap 'rm -f "$TMP_BIN"' EXIT
    compile_binary "$TMP_BIN"
    echo "Check passed: compiled ${#SWIFT_FILES[@]} Swift files (v$VERSION)"
    exit 0
fi

rm -rf "$APP_DIR"
mkdir -p "$MACOS"

compile_binary "$MACOS/AgentScreen"

cat > "$CONTENTS/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>AgentScreen</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>AgentScreen</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSScreenCaptureUsageDescription</key>
    <string>AgentScreen 需要屏幕录制权限以显示虚拟屏幕实时缩略图。</string>
</dict>
</plist>
PLIST

detect_signing_identity() {
    if [ -n "${CODESIGN_IDENTITY:-}" ]; then
        printf '%s\n' "$CODESIGN_IDENTITY"
        return
    fi

    local identities
    identities="$(security find-identity -v -p codesigning 2>/dev/null || true)"
    if printf '%s\n' "$identities" | grep -q '"AgentScreen Local Dev"'; then
        printf '%s\n' "AgentScreen Local Dev"
        return
    fi

    local apple_dev
    apple_dev="$(printf '%s\n' "$identities" | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | head -n 1)"
    if [ -n "$apple_dev" ]; then
        printf '%s\n' "$apple_dev"
        return
    fi

    printf '%s\n' "-"
}

SIGN_IDENTITY="$(detect_signing_identity)"
codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_DIR"

# Ad-hoc signatures change CDHash on every rebuild, so macOS may treat the new
# build as a different app and ask for Accessibility / Screen Recording again.
# Stale TCC entries are only cleared when --reset-tcc is passed explicitly.
if [ "$SIGN_IDENTITY" = "-" ] && [ "$RESET_TCC" -eq 1 ]; then
    tccutil reset Accessibility "$BUNDLE_ID" >/dev/null 2>&1 || true
    tccutil reset ScreenCapture "$BUNDLE_ID" >/dev/null 2>&1 || true
    echo "已重置 AgentScreen 的辅助功能与屏幕录制授权（--reset-tcc）。"
fi

echo "Built: $APP_DIR (v$VERSION, signed with: $SIGN_IDENTITY)"
if [ "$SIGN_IDENTITY" = "-" ]; then
    echo "Tip: ad-hoc 签名每次重编译 CDHash 都会变化，重装后系统可能要求重新授予辅助功能与屏幕录制权限；运行 ./scripts/setup_signing.sh 创建本地开发证书可持久保留授权。若授权状态异常，可加 --reset-tcc 显式重置。"
fi
