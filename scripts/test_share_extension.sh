#!/bin/bash
# Checks the iPhone share extension's photo reading
# (app/ios/ShareExtension/ShareViewController.swift) as a plain Mac program,
# built for Mac Catalyst: the same UIKit, no simulator and no signing.
# Needs Xcode and `flutter pub get` (for the receive_sharing_intent plugin,
# whose list type the extension hands to the app).
#
#   bash scripts/test_share_extension.sh
set -euo pipefail
cd "$(dirname "$0")/../app"

# The plugin's folder, from the packages `flutter pub get` picked.
plugin=$(python3 - <<'PY'
import json, urllib.parse
packages = json.load(open('.dart_tool/package_config.json'))['packages']
root = next(p['rootUri'] for p in packages if p['name'] == 'receive_sharing_intent')
print(urllib.parse.unquote(urllib.parse.urlparse(root).path))
PY
)
source="$plugin/ios/receive_sharing_intent/Sources/receive_sharing_intent/ReceiveSharingIntentPlugin.swift"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sdk=$(xcrun --sdk macosx --show-sdk-path)
catalyst=(-target "$(uname -m)-apple-ios17.0-macabi" -sdk "$sdk"
  -Fsystem "$sdk/System/iOSSupport/System/Library/Frameworks"
  -L "$sdk/System/iOSSupport/usr/lib/swift" -module-cache-path "$work/cache")

# The plugin's own types, without the half of the file that needs Flutter.
{
  echo 'import UIKit'
  echo 'import UniformTypeIdentifiers'
  sed -n '/^public let k/p' "$source"
  sed -n '/^public class SharedMediaFile/,$p' "$source"
} > "$work/plugin.swift"
xcrun swiftc "${catalyst[@]}" -emit-module -emit-library -static \
  -module-name receive_sharing_intent -emit-module-path "$work/receive_sharing_intent.swiftmodule" \
  -o "$work/libreceive_sharing_intent.a" "$work/plugin.swift"
# The Info.plist keys the page reads.
plutil -create xml1 "$work/Info.plist"
plutil -insert CFBundleIdentifier -string org.example.app.ShareExtension "$work/Info.plist"
plutil -insert AppGroupId -string group.example "$work/Info.plist"
xcrun swiftc "${catalyst[@]}" -I "$work" -L "$work" -lreceive_sharing_intent \
  -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$work/Info.plist" \
  -o "$work/check" ios/ShareExtension/ShareViewController.swift ios/ShareExtensionTests/main.swift

# The languages the extension has.
cp -R ios/ShareExtension/*.lproj "$work/"

mkdir "$work/files"
"$work/check" "$work/files"
"$work/check" "$work/files" chinese -AppleLanguages "(zh-Hans-CN)"
"$work/check" "$work/files" make-48mp
for kind in 48mp-file 48mp-bytes 48mp-uiimage; do "$work/check" "$work/files" "$kind"; done
