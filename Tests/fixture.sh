set -eu
out="$PWD/.build/smoke"
mkdir -p "$out"
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
target="$(uname -m)-apple-ios17.0-simulator"
xcrun --sdk iphonesimulator swiftc -target "$target" -sdk "$sdk" -swift-version 6 -O \
  -parse-as-library -emit-library -static -emit-module -module-name UphillProbe \
  -emit-module-path "$out/UphillProbe.swiftmodule" Sources/UphillProbe/*.swift -o "$out/libUphillProbe.a"
for mode in "$@"; do
  app="$out/$mode.app"
  mkdir -p "$app"
  cp Tests/Fixture/Info.plist "$app/"
  xcrun --sdk iphonesimulator swiftc -target "$target" -sdk "$sdk" -swift-version 6 \
    -parse-as-library -O -I "$out" -L "$out" -lUphillProbe -D "$mode" Tests/Fixture/Fixture.swift -o "$app/Fixture"
  codesign -fs - "$app"
done
