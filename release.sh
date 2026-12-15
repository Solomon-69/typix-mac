#!/bin/zsh
# Builds, signs (Developer ID, hardened runtime), notarizes and staples Typix.app, then makes
# dist/Typix.dmg (signed, notarized, stapled), dist/Typix-mac.zip and dist/SHA256SUMS.txt.
# Usage: ./release.sh      (TSA_URL=<timestamp server> only if the default Apple timestamp fails)
set -euo pipefail
cd ${0:A:h}
ID=${TYPIX_DEVELOPER_ID:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)}
[[ -n $ID ]] || { echo "No Developer ID Application certificate found"; exit 1; }
ENT=Resources/Typix.entitlements
./build.sh
rm -rf dist; mkdir -p dist
APP=build/Typix.app
xattr -cr $APP
codesign --force --deep --options runtime "--timestamp${TSA_URL:+=${TSA_URL}}" --entitlements $ENT --sign "$ID" $APP
codesign --verify --deep --strict $APP
ditto -c -k --keepParent $APP dist/notarize.zip
xcrun notarytool submit dist/notarize.zip --keychain-profile notary --wait | tail -3
xcrun stapler staple $APP
xcrun stapler validate $APP
rm dist/notarize.zip
ditto -c -k --keepParent $APP dist/Typix-mac.zip
# 15 Dec 2026 (council): the install window's headline is in the app's own font (Schibsted Grotesk), see tools/dmg_headline.mjs
node tools/dmg_headline.mjs dist/headline@2x.png >/dev/null
/usr/bin/python3 "$HOME/Code/Mac-Apps/tools/dmg/make_dmg.py" --app $APP --name Typix \
  --bg-image tools/dmg-background@2x.png --headline-png dist/headline@2x.png --out dist/Typix.dmg >/dev/null
rm dist/headline@2x.png
codesign --force "--timestamp${TSA_URL:+=${TSA_URL}}" --sign "$ID" dist/Typix.dmg
xcrun notarytool submit dist/Typix.dmg --keychain-profile notary --wait | tail -3
xcrun stapler staple dist/Typix.dmg
xcrun stapler validate dist/Typix.dmg
(cd dist && shasum -a 256 Typix.dmg Typix-mac.zip > SHA256SUMS.txt)
spctl --assess --type execute -vv $APP 2>&1 | head -3
echo DONE
