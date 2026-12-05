#!/bin/zsh
# Build AIUsage.app (universal: Apple Silicon + Intel), with the VS Code extension inside it.
#   ./build.sh            build only
#   ./build.sh --install  build, then install for this user (see install.sh)
#   ./build.sh --package  build, then make dist/AIUsage.zip to hand to someone else
set -e
cd "${0:A:h}"
APP=AIUsage.app
rm -rf $APP && mkdir -p $APP/Contents/MacOS $APP/Contents/Resources
cat > $APP/Contents/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.ai-usage-menubar</string>
  <key>CFBundleName</key><string>AIUsage</string>
  <key>CFBundleExecutable</key><string>AIUsage</string>
  <key>CFBundleShortVersionString</key><string>1.0.1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
TMP=$(mktemp -d)
for arch in arm64 x86_64; do
  swiftc -O -target $arch-apple-macos13 main.swift -o $TMP/AIUsage-$arch
done
lipo -create $TMP/AIUsage-arm64 $TMP/AIUsage-x86_64 -output $APP/Contents/MacOS/AIUsage
rm -rf $TMP
cp -R vscode $APP/Contents/Resources/vscode
codesign --force --deep -s - $APP   # ad-hoc signature so macOS runs the universal binary
echo "built $APP"

case "$1" in
  --install) ./install.sh ;;
  --package)
    rm -rf dist && mkdir -p dist/AIUsage
    cp -R $APP install.sh dist/AIUsage/
    mv dist/AIUsage/install.sh dist/AIUsage/Install.command
    cp INSTALL.txt dist/AIUsage/
    (cd dist && ditto -c -k --norsrc --noextattr --keepParent AIUsage AIUsage.zip && rm -rf AIUsage)
    echo "packaged dist/AIUsage.zip" ;;
esac
