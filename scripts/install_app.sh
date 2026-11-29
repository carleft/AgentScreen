#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUNDLE_ID="local.antigravity.AgentScreen"
APP_NAME="AgentScreen.app"
LEGACY_DIST_APP="$ROOT/dist/$APP_NAME"
INSTALL_DIR="${INSTALL_DIR:-/Applications}"
AUTO_LAUNCH=1
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

usage() {
    cat <<'EOF'
用法: ./scripts/install_app.sh [选项]

一键编译、打包、安装到 Applications 并启动 AgentScreen，方便本地测试。

选项:
  --user        安装到 ~/Applications（默认安装到 /Applications）
  --no-launch   安装完成后不自动启动应用
  -h, --help    显示本帮助信息

环境变量:
  INSTALL_DIR         自定义安装目录（默认 /Applications）
  CODESIGN_IDENTITY   代码签名身份（默认 "-" 即 ad-hoc 签名；指定本地证书可保留 TCC 权限）

示例:
  ./scripts/install_app.sh
  ./scripts/install_app.sh --user
  CODESIGN_IDENTITY="Apple Development: Your Name" ./scripts/install_app.sh
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --user)
            INSTALL_DIR="$HOME/Applications"
            shift
            ;;
        --no-launch)
            AUTO_LAUNCH=0
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "错误: 未知参数 '$1'" >&2
            usage >&2
            exit 1
            ;;
    esac
done

TARGET_APP="$INSTALL_DIR/$APP_NAME"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
STAGE_DIR="$(mktemp -d -t agentscreen-stage)"
trap 'rm -rf "$STAGE_DIR"' EXIT
STAGE_APP="$STAGE_DIR/$APP_NAME"

echo "==> [1/4] 检查并退出已运行的 AgentScreen GUI 实例..."
if pgrep -f "/AgentScreen\.app/Contents/MacOS/AgentScreen$" >/dev/null 2>&1; then
    osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
    for _ in 1 2 3 4 5; do
        if ! pgrep -f "/AgentScreen\.app/Contents/MacOS/AgentScreen$" >/dev/null 2>&1; then
            break
        fi
        sleep 0.3
    done
    # 仅兜底终止 GUI 进程，不影响 --mcp 桥接进程
    pkill -f "/AgentScreen\.app/Contents/MacOS/AgentScreen$" >/dev/null 2>&1 || true
fi

echo "==> [2/4] 编译并打包 AgentScreen v${VERSION}..."
"$ROOT/scripts/build_app.sh" --out "$STAGE_APP"

echo "==> [3/4] 安装到 ${TARGET_APP}..."
mkdir -p "$INSTALL_DIR"
if [ ! -w "$INSTALL_DIR" ]; then
    echo "错误: 目录 '$INSTALL_DIR' 无写入权限。可改用 './scripts/install_app.sh --user' 安装到 ~/Applications。" >&2
    exit 1
fi
PREV_INSTALLED=0
if [ -e "$TARGET_APP" ]; then
    PREV_INSTALLED=1
fi
rm -rf "$TARGET_APP"
ditto "$STAGE_APP" "$TARGET_APP"

# 清理历史遗留的 dist/AgentScreen.app，避免系统同时存在两个同 Bundle ID 的应用
if [ -e "$LEGACY_DIST_APP" ]; then
    if [ -x "$LSREGISTER" ]; then
        "$LSREGISTER" -u "$LEGACY_DIST_APP" >/dev/null 2>&1 || true
    fi
    rm -rf "$LEGACY_DIST_APP"
    rmdir "$ROOT/dist" >/dev/null 2>&1 || true
fi

if [ "$AUTO_LAUNCH" -eq 1 ]; then
    echo "==> [4/4] 启动 ${TARGET_APP}..."
    open "$TARGET_APP"
else
    echo "==> [4/4] 已跳过自动启动（--no-launch）"
fi

ACTUAL_SIGN="$(codesign -dvv "$TARGET_APP" 2>&1 | sed -n 's/^Authority=//p' | head -n 1 || true)"
if [ -z "$ACTUAL_SIGN" ]; then
    ACTUAL_SIGN="ad-hoc (-)"
fi

echo ""
echo "安装完成: $TARGET_APP (v${VERSION}, 签名: ${ACTUAL_SIGN})"
echo "MCP 命令路径: $TARGET_APP/Contents/MacOS/AgentScreen --mcp"
if [ "$ACTUAL_SIGN" = "ad-hoc (-)" ]; then
    echo "提示: 当前为 ad-hoc 签名，首次启动需重新授权；运行 ./scripts/setup_signing.sh 后即可在重装时保留权限。"
    if [ "$PREV_INSTALLED" -eq 1 ]; then
        echo "提示: 重装后若辅助功能/屏幕录制异常，可执行 ./scripts/build_app.sh --reset-tcc && ./scripts/install_app.sh，再重新授权。"
    fi
fi
