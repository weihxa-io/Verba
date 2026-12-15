#!/usr/bin/env bash
#
# 构建工作流画布（React Flow）前端资源 → web/workflow-canvas/dist
# 产物会被 Xcode 的 "Copy WorkflowCanvas" 阶段打进 App bundle。
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIR="$ROOT/web/workflow-canvas"

# 优先使用 PATH 里的 node/npm；找不到则尝试常见位置
if ! command -v npm >/dev/null 2>&1; then
  for p in "$HOME/.local/node/bin" /opt/homebrew/bin /usr/local/bin; do
    if [ -x "$p/npm" ]; then export PATH="$p:$PATH"; break; fi
  done
fi

if ! command -v npm >/dev/null 2>&1; then
  echo "错误：未找到 npm。请安装 Node.js。" >&2
  exit 1
fi

cd "$DIR"
if [ ! -d node_modules ]; then
  echo "==> npm install"
  npm install --no-audit --no-fund
fi
echo "==> npm run build"
npm run build
echo "==> 完成：$DIR/dist"
