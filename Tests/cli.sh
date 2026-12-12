set -eu
cli=$1
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
"$cli" --help | grep -q -- '--compare-launch'
echo '{"networkTransferMetrics":{"cumulativeWifiDownload":"100 kB"}}' > field.json
echo '{"Field / networkTransferMetrics.cumulativeWifiDownload":100}' > pass.json
echo '{"Field / networkTransferMetrics.cumulativeWifiDownload":80}' > fail.json
check() {
  expected=$1
  shift
  result=0
  "$cli" --metrickit field.json --require-targets "$@" || result=$?
  test "$result" = "$expected"
  test -s .uphill/report.json && test -s .uphill/report.html
}
check 0 --budgets pass.json
check 2 --budgets fail.json
check 1
grep -q 'No targets' .uphill/report.json
"$cli" init
test -s uphill.json
if "$cli" init; then exit 1; fi
"$cli" --metrickit field.json --budgets fail.json --compact > compact.txt
grep -q '100 → 80 kB' compact.txt
test -s .uphill/report.md
grep -q 'networkTransferMetrics' .uphill/report.md
if "$cli" --require-baseline; then exit 1; fi
