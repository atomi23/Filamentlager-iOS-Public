#!/usr/bin/env bash
# Real macOS XCTest gate. No CI dispatch, no network/credential access.
set -euo pipefail
test "$(uname -s)" = Darwin
git diff --quiet
git diff --cached --quiet
commit="$(git rev-parse HEAD)"
tree="$(git rev-parse HEAD^{tree})"
test -n "${EXPECTED_COMMIT:-}"
test -n "${EXPECTED_TREE:-}"
test "$commit" = "$EXPECTED_COMMIT"
test "$tree" = "$EXPECTED_TREE"
test -z "$(git ls-files --others --exclude-standard -- App Sources Tests scripts)"
test -z "$(git ls-files --others --ignored --exclude-standard -- ':(glob)App/**/*.swift' ':(glob)Sources/**/*.swift' ':(glob)Tests/**/*.swift' ':(glob)scripts/**/*.py' ':(glob)scripts/**/*.sh')"
mkdir -p output
python3 scripts/generate_project.py --check
for check in scripts/validate*.py; do python3 "$check"; done
set +e
swift test --configuration debug 2>&1 | tee output/native-test.log
statuses=("${PIPESTATUS[@]}")
status=${statuses[0]}
tee_status=${statuses[1]}
set -e
python3 - "$status" "$tee_status" "$commit" "$tree" <<'PY2'
import hashlib,json,pathlib,re,sys
status,tee_status,commit,tree=sys.argv[1:]
log=pathlib.Path("output/native-test.log").read_bytes()
text=log.decode("utf8","replace")
expected=sum(len(re.findall(r"^\s*func\s+test\w+\s*\(",p.read_text(encoding="utf8"),re.M)) for p in pathlib.Path("Tests").glob("*.swift"))
counts=re.findall(r"Executed\s+(\d+)\s+tests?,\s+with\s+(\d+)\s+failures?",text)
cases=max((int(n) for n,f in counts if int(f)==0),default=0)
all_green=bool(counts) and int(status)==0 and int(tee_status)==0 and expected>0 and cases>=expected and all(int(f)==0 for n,f in counts)
out={"schema":"filamentlager-native-xctest-v1","commit":commit,"tree":tree,"command":"swift test --configuration debug","exit_code":int(status),"tee_exit_code":int(tee_status),"source_test_methods":expected,"executed":cases,"log_sha256":hashlib.sha256(log).hexdigest(),"status":"PASS" if all_green else "HOLD"}
pathlib.Path("output/native-test-proof.json").write_text(json.dumps(out,indent=2)+"\n")
print(json.dumps(out))
if not all_green:raise SystemExit(1)
PY2
git diff --quiet
git diff --cached --quiet
