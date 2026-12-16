#!/bin/zsh
set -euo pipefail

root=${0:A:h:h}
sdk=${CLEWLINE_SWIFT_SDK:-/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk}
args=(--package-path "$root/App" --sdk "$sdk" -c "${1:-debug}")
swift build "${args[@]}" --product clewline
bin=$(swift build "${args[@]}" --show-bin-path)

mkdir -p "$root/build"
work=$(mktemp -d "$root/build/.clewline.XXXXXX")
trap 'rm -rf -- "$work"' EXIT
app="$work/Clewline.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/clewline" "$app/Contents/MacOS/"
cp "$root/Resources/Info.plist" "$app/Contents/"
ditto "$root/Resources/AgentIcons" "$app/Contents/Resources/AgentIcons"
swift -sdk "$sdk" -module-cache-path "$root/App/.build/icon-module-cache" "$root/Scripts/generate_icon.swift" "$app/Contents/Resources/Clewline.icns"
identity=${CLEWLINE_SIGN_IDENTITY:-}
if [[ -z "$identity" ]] && security find-identity -v -p codesigning 2>/dev/null | grep -F '"Caby Local Dev"' >/dev/null; then
    identity="Caby Local Dev"
fi
codesign --force --sign "${identity:--}" "$app"
codesign --verify --strict "$app"
rm -rf "$root/build/Clewline.app"
mv "$app" "$root/build/"
print -r -- "$root/build/Clewline.app"
