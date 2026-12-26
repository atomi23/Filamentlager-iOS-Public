from pathlib import Path
import json,re,subprocess,sys,tempfile,unittest
P=Path(__file__).resolve().parents[1]
G=(P/"scripts/native_test_gate.sh").read_text(encoding="utf-8")
class NativeProofGate(unittest.TestCase):
    def test_strict_same_tree_and_real_xctest(self):
        for token in ('test "$(uname -s)" = Darwin','test -n "${EXPECTED_COMMIT:-}"','test -n "${EXPECTED_TREE:-}"','git ls-files --others','swift test --configuration debug','statuses=("${PIPESTATUS[@]}")','int(tee_status)==0','if not all_green:raise SystemExit(1)'):
            self.assertIn(token,G)
        self.assertIn('EXPECTED_COMMIT="$GITHUB_SHA"',(P/".github/workflows/build-unsigned-ipa.yml").read_text(encoding="utf-8"))
    def test_parser_positive_and_failure_cases(self):
        script=G.split("<<'PY2'\n",1)[1].split("\nPY2",1)[0]
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);(root/"output").mkdir();(root/"Tests").mkdir()
            (root/"Tests/Test.swift").write_text("func testOne() {}\nfunc testTwo() {}",encoding="utf-8")
            for code,tee,log,passed in [(0,0,"Executed 2 tests, with 0 failures",True),(0,0,"Executed 1 test, with 0 failures",False),(1,0,"Executed 2 tests, with 0 failures",False),(0,1,"Executed 2 tests, with 0 failures",False),(0,0,"Executed 2 tests, with 1 failure",False),(0,0,"Build succeeded",False)]:
                (root/"output/native-test.log").write_text(log,encoding="utf-8")
                run=subprocess.run([sys.executable,"-c",script,str(code),str(tee),"a"*40,"b"*40],cwd=root,capture_output=True)
                self.assertEqual(run.returncode==0,passed)
                proof=json.loads((root/"output/native-test-proof.json").read_text())
                self.assertEqual(proof["status"]=="PASS",passed)
if __name__=="__main__":unittest.main()
