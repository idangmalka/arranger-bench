#!/bin/sh
# Builds dist/Arranger Bench.app for Apple Silicon and Intel.
set -eu
VERSION=${VERSION:-0.4.0}
cd "$(dirname "$0")/.."
swift build -c release --arch arm64 --arch x86_64
BIN=$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)
APP="dist/Arranger Bench.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/ArrangerBench" "$APP/Contents/MacOS/"
cp LICENSE THIRD-PARTY.md "$APP/Contents/Resources/"
swift scripts/icon.swift .build/AppIcon.iconset
iconutil -c icns .build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.idangmalka.arranger-bench</string>
<key>CFBundleName</key><string>Arranger Bench</string>
<key>CFBundleExecutable</key><string>ArrangerBench</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.music</string>
<key>LSMultipleInstancesProhibited</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>UTExportedTypeDeclarations</key><array><dict>
<key>UTTypeIdentifier</key><string>io.github.idangmalka.arranger-bench.project</string>
<key>UTTypeDescription</key><string>Arranger Bench Project</string>
<key>UTTypeConformsTo</key><array><string>com.apple.package</string></array>
<key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>abench</string></array></dict>
</dict></array>
<key>CFBundleDocumentTypes</key><array>
<dict>
<key>CFBundleTypeName</key><string>Arranger Bench Project</string>
<key>CFBundleTypeRole</key><string>Editor</string>
<key>LSHandlerRank</key><string>Owner</string>
<key>LSTypeIsPackage</key><true/>
<key>LSItemContentTypes</key><array><string>io.github.idangmalka.arranger-bench.project</string></array>
</dict>
<dict>
<key>CFBundleTypeName</key><string>Samples and styles</string>
<key>CFBundleTypeRole</key><string>Viewer</string>
<key>LSHandlerRank</key><string>Alternate</string>
<key>CFBundleTypeExtensions</key><array><string>ksc</string><string>kmp</string><string>ksf</string><string>sf2</string><string>pcm</string><string>pcg</string><string>wav</string><string>wave</string><string>aif</string><string>aiff</string><string>aifc</string><string>caf</string><string>flac</string><string>mp3</string><string>m4a</string><string>mid</string><string>midi</string><string>kar</string><string>sty</string><string>stg</string><string>pad</string><string>pdc</string><string>prs</string><string>sst</string><string>bcs</string><string>pcs</string><string>fps</string></array>
</dict>
<dict>
<key>CFBundleTypeName</key><string>Folder of samples or styles</string>
<key>CFBundleTypeRole</key><string>Viewer</string>
<key>LSHandlerRank</key><string>None</string>
<key>LSItemContentTypes</key><array><string>public.folder</string></array>
</dict></array>
</dict></plist>
P
plutil -lint -s "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
echo "Built $APP"
