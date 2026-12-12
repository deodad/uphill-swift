set -eu
cli=$1
bash Tests/fixture.sh SLOW MOVED FAILED
cd .build/smoke
study=$(mktemp -d "$PWD/guardrails.XXXXXXXX")/study
"$cli" start SLOW.app --metric 'Responsiveness / Load trails' --action 'Responsiveness / Open list' \
  --match 'Quality / Trail IDs' --tolerance-ms 50 --runs 6 --study "$study"
code=0
"$cli" trial FAILED.app --study "$study" || code=$?
test "$code" = 1
grep -q 'exited with status 17' "$study/trial-1/result.json"
code=0
"$cli" trial MOVED.app --study "$study" || code=$?
test "$code" = 2
test "$(plutil -extract comparison.verdict raw "$study/trial-2/result.json")" = faster
test "$(plutil -extract gates.action.verdict raw "$study/trial-2/result.json")" = slower
test "$(plutil -extract decision raw "$study/trial-2/feedback.json")" = 'not selected'
if "$cli" confirm 2 --study "$study"; then exit 1; fi
test ! -d "$study/confirmation"
