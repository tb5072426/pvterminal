#!/bin/bash
# 每次改动 App 都要跑一次：小版本 +0.1，构建号 +1
# 用法：bash bump_version.sh
set -euo pipefail
cd "$(dirname "$0")"
PL=PVTerminal/Info.plist
cur=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PL")
build=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$PL")
major=${cur%%.*}
minor=${cur#*.}
newminor=$((minor + 1))
new="$major.$newminor"
nb=$((build + 1))
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $new" "$PL"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $nb" "$PL"
echo "版本号已更新：$cur -> $new（build $build -> $nb）"
