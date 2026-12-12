set -eu
cli=$1
bash Tests/fixture.sh CONTROL SLOW
cd .build/smoke
"$cli" --compare-probe SLOW.app --app CONTROL.app --metric "Responsiveness / Load trails" \
  --match "Quality / Trail count" --tolerance-ms 50 --runs 6 --output demo
test "$(plutil -extract probeComparison.verdict raw demo/report.json)" = faster
test -s demo/pairs.json && test -s demo/report.md
"$cli" --pairs demo/pairs.json --metric "Responsiveness / Load trails" --match "Quality / Trail count" \
  --tolerance-ms 50 --compact --output replay
test "$(plutil -extract probeComparison.verdict raw replay/report.json)" = faster
