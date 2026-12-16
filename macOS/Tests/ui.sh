#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=".build/Проверка.app"
mkdir -p "$app/Contents/MacOS"
cp Resources/Info.plist "$app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string local.zaryad.sandboxcheck "$app/Contents/Info.plist"
cat Sources/App.swift Tests/Scenario.swift > .build/TestApp.swift
Tools/compiler.sh -D TRAY_TEST -target "$(uname -m)-apple-macos13.0" .build/TestApp.swift Sources/{Device,Polling,Hardware,Radio,MacReports,Monitor,Pixel,Panel}.swift -o "$app/Contents/MacOS/Zaryad"
codesign --force -s - "$app"
