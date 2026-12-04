#!/usr/bin/env bash
#
# 构建「知言」并打包为 DMG（ad-hoc 签名，未公证）。
#
# 用法：
#   ARCH=arm64  ./scripts/package.sh   # Apple 芯片版 → 知言-<版本>-arm64.dmg
#   ARCH=intel  ./scripts/package.sh   # Intel 版   → 知言-<版本>-intel.dmg
#   ARCH=universal ./scripts/package.sh # 通用版（本地用，非发布产物）
#
# 环境变量：
#   VERSION       版本号（默认取工程 MARKETING_VERSION）
#   BUILD_NUMBER  构建号（默认取时间戳）
#   ARCH          目标架构：arm64 | intel | universal（默认 universal）
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

SCHEME="Verba"
PROJECT="Verba.xcodeproj"
APP_NAME="知言"
# 发布产物文件名用 ASCII，避免 GitHub 清洗中文附件名（App 与磁盘卷名仍为「知言」）
ARTIFACT_NAME="Verba"
DIST_DIR="$ROOT/dist"

# 目标架构
ARCH="${ARCH:-universal}"
case "$ARCH" in
  universal) XCODE_ARCHS="arm64 x86_64"; DMG_TAG="universal" ;;
  arm64)     XCODE_ARCHS="arm64";        DMG_TAG="arm64" ;;
  x86_64|intel) XCODE_ARCHS="x86_64";    DMG_TAG="intel" ;;
  *) echo "错误：未知 ARCH='$ARCH'（可选 arm64 / intel / universal）" >&2; exit 1 ;;
esac

# 版本号：优先环境变量，其次工程 MARKETING_VERSION
if [ -z "${VERSION:-}" ]; then
  VERSION="$(xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release -showBuildSettings 2>/dev/null \
    | awk -F' = ' '/[[:space:]]MARKETING_VERSION = /{print $2; exit}')"
fi
VERSION="${VERSION:-0.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-$(date +%Y%m%d%H%M)}"

DERIVED="$ROOT/build/package-derived-$DMG_TAG"
STAGE="$ROOT/build/dmg-stage-$DMG_TAG"

echo "==> 构建 $APP_NAME ${VERSION} (${BUILD_NUMBER}) 架构=${XCODE_ARCHS}"
rm -rf "$DERIVED"
xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
  -derivedDataPath "$DERIVED" \
  ARCHS="$XCODE_ARCHS" ONLY_ACTIVE_ARCH=NO \
  MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=YES \
  build

APP_PATH="$DERIVED/Build/Products/Release/$APP_NAME.app"
if [ ! -d "$APP_PATH" ]; then
  echo "错误：未找到 $APP_PATH" >&2
  exit 1
fi

echo "==> 架构检查"
lipo -info "$APP_PATH/Contents/MacOS/$APP_NAME"
echo "==> 内置搜索运行时"
ls -1 "$APP_PATH/Contents/Resources/Starry" 2>/dev/null || echo "(无)"

echo "==> 制作 DMG"
rm -rf "$STAGE"
rm -f "$DIST_DIR/$ARTIFACT_NAME-${VERSION}-${DMG_TAG}.dmg"
mkdir -p "$STAGE" "$DIST_DIR"
cp -R "$APP_PATH" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

DMG="$DIST_DIR/$ARTIFACT_NAME-${VERSION}-${DMG_TAG}.dmg"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null

echo "==> 完成：$DMG"
