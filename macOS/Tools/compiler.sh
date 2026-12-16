#!/bin/bash
set -euo pipefail
mkdir -p .build
args=(-module-cache-path "$PWD/.build/cache" -sdk "$(xcrun --show-sdk-path)")
# Некоторые версии Command Line Tools содержат два определения SwiftBridging.
# Пустая карта видна только этому компилятору. Установленный SDK не меняется.
inc="$(dirname "$(xcrun --find swiftc)")/../include/swift"
if [[ -f "$inc/module.modulemap" && -f "$inc/bridging.modulemap" ]] && grep -q 'module SwiftBridging' "$inc/module.modulemap"; then
    inc="$(cd "$inc" && pwd -P)"
    : > .build/empty.modulemap
    printf '{"version":0,"roots":[{"type":"file","name":"%s/module.modulemap","external-contents":"%s/.build/empty.modulemap"}]}' "$inc" "$PWD" > .build/overlay.json
    args+=(-vfsoverlay "$PWD/.build/overlay.json" -Xcc -ivfsoverlay -Xcc "$PWD/.build/overlay.json")
fi
exec xcrun swiftc "${args[@]}" "$@"
