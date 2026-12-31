#!/bin/zsh
# Builds dist/Hakeem.app. Set SIGN_ID to a signing identity; without it the app is signed for this Mac only.
# UNIVERSAL=1 builds for both Apple silicon and Intel.
set -euo pipefail
cd "${0:h}/.."
VERSION=${VERSION:-0.2.0}
FLAGS=(-c release)
[[ -n ${UNIVERSAL:-} ]] && FLAGS+=(--arch arm64 --arch x86_64)
swift build $FLAGS --product Hakeem
APP=dist/Hakeem.app
rm -rf dist/Hakeem.app dist/icon.iconset
mkdir -p $APP/Contents/MacOS $APP/Contents/Resources dist/icon.iconset
cp "$(swift build $FLAGS --show-bin-path)/Hakeem" $APP/Contents/MacOS/Hakeem
strip -S -x $APP/Contents/MacOS/Hakeem   # debug records hold paths of the Mac it was built on
swift scripts/icon.swift dist/icon.iconset
iconutil -c icns dist/icon.iconset -o $APP/Contents/Resources/Hakeem.icns
rm -rf dist/icon.iconset
cat > $APP/Contents/Info.plist <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.hostx0.hakeem</string>
<key>CFBundleName</key><string>Hakeem</string>
<key>CFBundleExecutable</key><string>Hakeem</string>
<key>CFBundleIconFile</key><string>Hakeem</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>ar</string><string>en</string></array>
<key>NSDocumentsFolderUsageDescription</key><string>Hakeem looks for build files of idle projects in Documents. / الحكيم يدور على ملفات بناء المشاريع الساكنة داخل المستندات.</string>
<key>NSDownloadsFolderUsageDescription</key><string>Hakeem lists large old downloads for you to decide on. / الحكيم يعرضلك التنزيلات الكبيرة القديمة حتى تقرر.</string>
</dict></plist>
P
STAMP=(); [[ ${SIGN_ID:-} == "Developer ID"* ]] && STAMP=(--timestamp)
codesign --force --options runtime $STAMP --sign "${SIGN_ID:--}" $APP
codesign --verify --strict $APP && echo "built $APP"
