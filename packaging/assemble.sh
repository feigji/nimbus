#!/bin/bash
# 组装 Nimbus.app：SwiftPM release 产物 + packaging/ 里的 Info.plist 与引擎资源。
# 用法：bash packaging/assemble.sh
# 产物：build/Nimbus.app（已 ad-hoc 签名）
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RES_SRC="$ROOT/packaging/resources"
APP="$ROOT/build/Nimbus.app"

# 仓库里的二进制资源以 base64 分片存放（推送通道只收 UTF-8 文本）；
# 本地已有原文件时跳过，CI 全新 checkout 时在此还原。
if [ ! -f "$RES_SRC/Nimbus (bdpan)" ] && ls "$RES_SRC"/bdpan.b64.part-* >/dev/null 2>&1; then
  echo "==> 还原 bdpan 二进制（base64 分片）"
  cat "$RES_SRC"/bdpan.b64.part-* | base64 -d > "$RES_SRC/Nimbus (bdpan)"
  chmod +x "$RES_SRC/Nimbus (bdpan)"
fi
if [ ! -f "$RES_SRC/AppIcon.icns" ] && [ -f "$RES_SRC/AppIcon.icns.b64" ]; then
  echo "==> 还原 AppIcon.icns（base64）"
  base64 -d < "$RES_SRC/AppIcon.icns.b64" > "$RES_SRC/AppIcon.icns"
fi

echo "==> swift build -c release"
swift build -c release --package-path "$ROOT"
BIN="$ROOT/.build/release/Nimbus"
test -x "$BIN" || { echo "找不到构建产物 $BIN"; exit 1; }

echo "==> 组装 $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/scripts"
cp "$BIN" "$APP/Contents/MacOS/Nimbus"
cp "$ROOT/packaging/Info.plist" "$APP/Contents/Info.plist"
cp "$RES_SRC/Nimbus (bdpan)" "$APP/Contents/Resources/Nimbus (bdpan)"
cp "$RES_SRC/scripts/login.sh" "$APP/Contents/Resources/scripts/login.sh"
cp "$RES_SRC/VERSION" "$APP/Contents/Resources/VERSION"
cp "$RES_SRC/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
# PanSou 搜索服务（v0.5.28）：CI 里 go build 出来的二进制，
# 打进 Resources/Nimbus (pansou)；版本钉（PanSou/VERSION）也打进 Resources，
# 设置页读它显示版本。本地跑 assemble.sh 时没有 pansou 二进制
# 会在这里明确报错——CI 的 build.yml 会先把它编出来。
test -x "$RES_SRC/Nimbus (pansou)" || { echo "找不到 PanSou 二进制 $RES_SRC/Nimbus (pansou)（CI 里 go build 产物；本地请先按 build.yml 的 PanSou 步骤编一份）"; exit 1; }
cp "$RES_SRC/Nimbus (pansou)" "$APP/Contents/Resources/Nimbus (pansou)"
cp "$ROOT/PanSou/VERSION" "$APP/Contents/Resources/PanSou-VERSION"
# login.sh 是从 PATH 里找 bdpan 的（Engine 的 runLoginScript 会把
# Resources 放进 PATH），而包内二进制已经改名叫 Nimbus (bdpan)——
# 在这里留一个同名符号链接指向它，登录路不断；转存等操作走 Engine
# 直接按新名字调，不走这个链接。
ln -sf "Nimbus (bdpan)" "$APP/Contents/Resources/bdpan"
chmod +x "$APP/Contents/MacOS/Nimbus" "$APP/Contents/Resources/Nimbus (bdpan)" \
         "$APP/Contents/Resources/Nimbus (pansou)" "$APP/Contents/Resources/scripts/login.sh"

echo "==> ad-hoc 签名"
codesign --force --deep --sign - "$APP"

echo "==> 完成：$APP"
