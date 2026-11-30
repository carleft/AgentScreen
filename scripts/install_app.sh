#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
INSTALL_DIR="$HOME/.local/share/agent-screen"
BIN_DIR="$HOME/.local/bin"
APP_NAME="AgentScreen.app"
TARGET_APP="$INSTALL_DIR/$APP_NAME"
STAGE_DIR=""

cleanup() {
    if [ -n "$STAGE_DIR" ]; then rm -rf "$STAGE_DIR"; fi
}
trap cleanup EXIT

if [ "$(uname -s)" != "Darwin" ] || [ "$(uname -m)" != "arm64" ]; then
    echo "AgentScreen requires macOS on Apple Silicon (arm64)." >&2
    exit 1
fi
if ! command -v swiftc >/dev/null 2>&1; then
    echo "Xcode Command Line Tools are required. Install them with: xcode-select --install" >&2
    exit 1
fi
if [ ! -f "$ROOT/Sources/AgentScreen/App/EntryPoint.swift" ]; then
    echo "Not an AgentScreen source checkout: $ROOT" >&2
    exit 1
fi

if [ "${AGENT_SCREEN_CONFIRM_INSTALL:-}" != "yes" ]; then
    printf 'This installs AgentScreen %s to:\n  %s\n  %s/agent-screen\nIt does not install to /Applications or grant macOS permissions. Continue? [y/N] ' \
        "$(tr -d '[:space:]' < "$ROOT/VERSION")" "$INSTALL_DIR/$APP_NAME" "$BIN_DIR"
    read -r answer
    case "$answer" in
        y|Y|yes|YES) ;;
        *) echo "Installation cancelled."; exit 0 ;;
    esac
fi

mkdir -p "$INSTALL_DIR" "$BIN_DIR"
if [ ! -w "$INSTALL_DIR" ] || [ ! -w "$BIN_DIR" ]; then
    echo "Install directories must be writable: $INSTALL_DIR and $BIN_DIR" >&2
    exit 1
fi
STAGE_DIR="$(mktemp -d "$INSTALL_DIR/.stage.XXXXXX")"
STAGE_APP="$STAGE_DIR/$APP_NAME"
"$ROOT/scripts/build_app.sh" --out "$STAGE_APP"

if pgrep -f "$TARGET_APP/Contents/MacOS/AgentScreen( --service)?$" >/dev/null 2>&1; then
    /usr/bin/osascript -e 'tell application id "local.antigravity.AgentScreen" to quit' >/dev/null 2>&1 || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        pgrep -f "$TARGET_APP/Contents/MacOS/AgentScreen( --service)?$" >/dev/null 2>&1 || break
        sleep 0.2
    done
    /usr/bin/pkill -f "$TARGET_APP/Contents/MacOS/AgentScreen --service$" >/dev/null 2>&1 || true
fi

rm -rf "$TARGET_APP"
ditto "$STAGE_APP" "$TARGET_APP"
ln -sfn "$TARGET_APP/Contents/MacOS/AgentScreen" "$BIN_DIR/agent-screen"

VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
printf 'Installed AgentScreen %s\nApp: %s\nCLI: %s/agent-screen\n' "$VERSION" "$TARGET_APP" "$BIN_DIR"
case ":$PATH:" in
    *":$BIN_DIR:"*) ;;
    *) printf 'Add %s to PATH, then open a new terminal.\n' "$BIN_DIR" ;;
esac
printf 'Verify with: %s/agent-screen status\n' "$BIN_DIR"
