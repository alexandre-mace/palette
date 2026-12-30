#!/bin/zsh
# Assemble Palette.app signée en local (ad hoc).
# --install la copie dans /Applications et la relance.
set -e
cd -- "${0:A:h}"
APP="build/Palette.app"
CONTENTS="$APP/Contents"

rm -rf "$APP"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"
swift build -c release --product Palette
cp .build/release/Palette "$CONTENTS/MacOS/Palette"
cp -R .build/release/palette_PaletteKit.bundle "$CONTENTS/Resources/"
rm -rf build/AppIcon.iconset
swift Tools/make-icon.swift build/AppIcon.iconset
iconutil -c icns -o "$CONTENTS/Resources/AppIcon.icns" build/AppIcon.iconset

cat > "$CONTENTS/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Palette</string>
<key>CFBundleDisplayName</key><string>Palette</string>
<key>CFBundleIdentifier</key><string>local.palette</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleExecutable</key><string>Palette</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>LSUIElement</key><true/>
<key>NSAppleEventsUsageDescription</key><string>Palette demande au Finder de mettre à la corbeille les fichiers protégés d'une app désinstallée.</string>
<key>LSMinimumSystemVersion</key><string>14.4</string>
</dict></plist>
PLIST

# Exigence fixée sur l'identifiant : les autorisations survivent aux recompilations.
codesign --force --sign - --identifier local.palette -r='designated => identifier "local.palette"' "$APP"
echo "$APP prête"

if [[ "$1" == "--install" ]]; then
  pkill -x Palette && sleep 1 || true
  rm -rf /Applications/Palette.app
  cp -R "$APP" /Applications/
  open /Applications/Palette.app
  echo "Installée dans /Applications et lancée"
fi
