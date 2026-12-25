#!/bin/bash
# 从仓库资源构建独立应用，测试快照和模拟数据库不进入发布包。
set -euo pipefail
cd "$(dirname "$0")"
dest="$(mktemp -d "$PWD/.build.XXXXXX")"
trap 'rm -rf "$dest"' EXIT
app="$dest/AIBoard.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/src"
cp resources/Info.plist "$app/Contents/"
cp resources/AppIcon.icns "$app/Contents/Resources/"
cp src/{board,rules,sources,store}.py "$app/Contents/Resources/src/"
/usr/bin/python3 -B -m unittest discover -s tests
/usr/bin/swiftc -target arm64-apple-macos13.0 -O -module-name AIBoard src/main.swift -o "$app/Contents/MacOS/AIBoard"
/usr/bin/codesign --force --sign - "$app"
/usr/bin/codesign --verify --deep --strict "$app"
/usr/bin/python3 -B tests/preview.py "$dest" "$app/Contents/MacOS/AIBoard"
/usr/bin/swift tests/pixels.swift "$dest"
/usr/bin/swift tests/displays.swift "$dest"
/bin/bash tests/controller.sh "$dest"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' resources/Info.plist)
name="AIBoard-$version-macOS-arm64.zip"
mkdir -p dist
/usr/bin/ditto -c -k --norsrc --keepParent "$app" "$dest/$name"
/usr/bin/python3 -B tests/privacy.py --snapshots "$dest" --package "$dest/$name"
/usr/bin/python3 -B tests/package.py "$dest/$name"
mv "$dest/$name" dist/
(cd dist && shasum -a 256 "$name" > SHA256SUMS.txt)
mkdir -p build
cp "$dest/preview/"{collapsed,expanded,expanded-light}.png build/
cp "$dest/memo/expanded-light.png" build/memo.png
echo "dist/$name"
