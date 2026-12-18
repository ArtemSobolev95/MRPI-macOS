#!/bin/bash
#
# Builds the universal plugin (Apple silicon + Intel) and packs it:
#   TARGET=isix  ./package.sh  ->  dist/Neurodegeneration-IsiX-<version>.zip
#   TARGET=horos ./package.sh  ->  dist/Neurodegeneration-Horos-<version>.zip
#
set -euo pipefail
cd "$(dirname "$0")"
TARGET="${TARGET:-isix}"
if [ "$TARGET" = "horos" ]; then BUILD=build-horos; HOSTNAME=Horos; else BUILD=build; HOSTNAME=IsiX; fi
TARGET="$TARGET" ./build.sh

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" $BUILD/Neurodegeneration.osirixplugin/Contents/Info.plist)
NAME="Neurodegeneration-$HOSTNAME-$VERSION"
STAGE="dist/$NAME"
rm -rf "$STAGE" "dist/$NAME.zip"
mkdir -p "$STAGE"
cp -R $BUILD/Neurodegeneration.osirixplugin "$STAGE/"
cp "Distribution/$HOSTNAME/Install Neurodegeneration.command" "$STAGE/"
chmod +x "$STAGE/Install Neurodegeneration.command"
sed "s/@VERSION@/$VERSION/g" "Distribution/$HOSTNAME/README.txt" > "$STAGE/README.txt"
cp LICENSE "$STAGE/"
codesign --verify --deep "$STAGE/Neurodegeneration.osirixplugin"
echo "==> Architectures: $(lipo -archs "$STAGE/Neurodegeneration.osirixplugin/Contents/MacOS/Neurodegeneration")"
(cd dist && ditto -c -k --sequesterRsrc --keepParent "$NAME" "$NAME.zip")
echo "==> Package: $(pwd)/dist/$NAME.zip"
