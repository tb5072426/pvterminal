#!/bin/bash
# 在 macOS 上编译出未签名 ipa（不需要开发者账号、不需要证书）
set -euo pipefail
cd "$(dirname "$0")"

rm -rf build
mkdir -p build

echo "== 编译（不签名） =="
xcodebuild \
  -project PVTerminal.xcodeproj \
  -scheme PVTerminal \
  -configuration Release \
  -sdk iphoneos \
  -derivedDataPath build/dd \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build

APP_DIR="build/dd/Build/Products/Release-iphoneos"
APP="$APP_DIR/PVTerminal.app"
if [ ! -d "$APP" ]; then
  echo "编译失败：找不到 $APP"
  exit 1
fi

echo "== 打包 ipa =="
mkdir -p build/Payload
cp -R "$APP" build/Payload/
cd build
rm -f PVTerminal-unsigned.ipa
zip -qr PVTerminal-unsigned.ipa Payload
cd ..
ls -lh build/PVTerminal-unsigned.ipa
echo "完成：$(pwd)/build/PVTerminal-unsigned.ipa"
