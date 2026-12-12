set -eu
cli=$1
bash Tests/fixture.sh SLOW CONTROL
cd .build/smoke
study=$(mktemp -d "$PWD/example.XXXXXXXX")/study
"$cli" start SLOW.app --action 'Responsiveness / Open list' --metric 'Responsiveness / Load trails' --match 'Quality / Trail IDs' \
  --runs 6 --tolerance-ms 50 --holdout reorder --study "$study"
"$cli" trial CONTROL.app --study "$study"
"$cli" confirm 1 --study "$study"
"$cli" history --study "$study"
test "$(plutil -extract decision raw "$study/trial-1/result.json")" = provisional
test "$(plutil -extract decision raw "$study/confirmation/result.json")" = accepted
if "$cli" confirm 1 --study "$study"; then exit 1; fi
