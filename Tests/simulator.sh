set -eu
cli=$1
out="$PWD/.build/smoke"
bash Tests/demo.sh "$cli"
bash Tests/fixture.sh DELAY
cd "$out"
"$cli" check --app CONTROL.app --ready trail --output smoke
test -s smoke/report.html
grep -q 'Resume · CPU time' smoke/report.json
rc=0
"$cli" --compare-launch CONTROL.app --app DELAY.app --runs 3 --tolerance-ms 250 --output comparison || rc=$?
test "$rc" = 2
test "$(plutil -extract launchComparison.verdict raw comparison/report.json)" = slower
