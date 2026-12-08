#!/bin/zsh
# Builds build/Typix.app (arm64 + x86_64), not signed. Usage: ./build.sh
set -euo pipefail
cd ${0:A:h}
rm -rf build; mkdir -p build/obj
APP=build/Typix.app
mkdir -p $APP/Contents/MacOS $APP/Contents/Resources
for arch in arm64 x86_64; do
  swiftc -O -target $arch-apple-macos13.0 -o build/obj/Typix-$arch Sources/main.swift
done
lipo -create build/obj/Typix-arm64 build/obj/Typix-x86_64 -output $APP/Contents/MacOS/Typix
cp Resources/Info.plist $APP/Contents/Info.plist
cp Resources/AppIcon.icns $APP/Contents/Resources/AppIcon.icns
printf 'APPL????' > $APP/Contents/PkgInfo
rm -rf build/obj
echo "built $APP"
