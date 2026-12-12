set -eu
cli=$1
out="$PWD/.build/smoke"
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
for mode in CONTROL DELAY; do
  app="$out/$mode.app"
  mkdir -p "$app"
  cp Tests/Fixture/Info.plist "$app/"
  xcrun --sdk iphonesimulator swiftc -target "$(uname -m)-apple-ios17.0-simulator" -sdk "$sdk" \
    -parse-as-library -O -D "$mode" Tests/Fixture/Fixture.swift -o "$app/Fixture"
  codesign -fs - "$app"
done
cd "$out"
"$cli" --app CONTROL.app --ready trail --runs 1 --output smoke
test -s smoke/report.html
grep -q 'Resume · CPU time' smoke/report.json
rc=0
"$cli" --compare-launch CONTROL.app --app DELAY.app --runs 3 --tolerance-ms 250 --output comparison || rc=$?
test "$rc" = 2
test "$(plutil -extract launchComparison.verdict raw comparison/report.json)" = slower
