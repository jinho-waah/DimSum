#!/bin/bash
# 앱을 빌드해 /Applications/DimSum.app 으로 설치한다.
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
APP="build/DimSum.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cp "$(swift build -c release --show-bin-path)/DimSum" "$APP/Contents/MacOS/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>local.dimsum</string>
    <key>CFBundleName</key><string>DimSum</string>
    <key>CFBundleExecutable</key><string>DimSum</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>3</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
# 늘 같은 인증서로 서명해야 다시 설치해도 입력 모니터링 허용이 유지된다.
# Apple 개발자 인증서가 생기면 이 이름만 바꾼다.
IDENTITY="${DIMSUM_IDENTITY:-DimSum Local Signing}"
if ! security find-certificate -c "$IDENTITY" >/dev/null 2>&1; then
    echo "인증서 '$IDENTITY'가 없어 임시 서명합니다. 설치 후 입력 모니터링을 다시 허용해야 합니다."
    IDENTITY="-"
fi
codesign --force --sign "$IDENTITY" "$APP"
# 같은 앱이 두 군데 있으면 권한과 로그인 항목이 엇갈리므로 옮긴다.
rm -rf /Applications/DimSum.app
mv "$APP" /Applications/
echo "완료: /Applications/DimSum.app"
