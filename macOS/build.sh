#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app=".build/Заряд.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/ru.lproj" .build/Zaryad.iconset
cp Resources/Info.plist "$app/Contents/Info.plist"
printf '"CFBundleDisplayName" = "Заряд";\n"CFBundleName" = "Заряд";\n' > "$app/Contents/Resources/ru.lproj/InfoPlist.strings"
Tools/compiler.sh Sources/Device.swift Sources/Panel.swift Sources/Pixel.swift Tools/Draw.swift -o .build/Draw
.build/Draw icons
cp Resources/Zaryad.icns "$app/Contents/Resources/Zaryad.icns"
args=(-O -whole-module-optimization -module-name Zaryad)
for arch in arm64 x86_64; do
    echo "Сборка $arch"
    Tools/compiler.sh "${args[@]}" -target "$arch-apple-macos13.0" Sources/*.swift -o ".build/Zaryad-$arch"
done
lipo -create .build/Zaryad-arm64 .build/Zaryad-x86_64 -output "$app/Contents/MacOS/Zaryad"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict --all-architectures --verbose=2 "$app"
ditto -c -k --keepParent "$app" .build/Zaryad-macOS.zip
echo "Готово: $app"
