import pathlib,struct,sys,unittest
sys.dont_write_bytecode=True
from verify_optional_foundation_models import verify
P=pathlib.Path(__file__).resolve().parents[1]

def dylib(command):
    s=b"/System/Library/Frameworks/FoundationModels.framework/FoundationModels\0"
    length=(24+len(s)+7)&~7
    return struct.pack("<6I",command,length,24,0,0,0)+s+b"\0"*(length-24-len(s))

def binary(commands,minimum=0x100000):
    commands=[struct.pack("<6I",0x32,24,2,minimum,0x1A0500,0)]+commands
    body=b"".join(commands)
    return struct.pack("<8I",0xFEEDFACF,0x0100000C,0,2,len(commands),len(body),0,0)+body

class OptionalFoundationModelsGate(unittest.TestCase):
    def test_exact_weak_allowed(self):
        self.assertEqual(len(verify(binary([dylib(0x80000018)]))),1)
    def test_strong_absent_and_wrong_minos_hold(self):
        for b in (binary([]),binary([dylib(0xC)]),binary([dylib(0x80000018),dylib(0xC)]),binary([dylib(0x80000018)],0x1A0000)):
            with self.assertRaises(AssertionError):verify(b)
    def test_real_native_build_enforces_gate(self):
        w=(P/".github/workflows/build-unsigned-ipa.yml").read_text()
        g=(P/"scripts/generate_project.py").read_text()
        self.assertIn('python3 scripts/verify_optional_foundation_models.py "$app/Filamentlager"',w)
        self.assertIn('OTHER_LDFLAGS[sdk=iphoneos26*]',g)
        self.assertIn('-weak_framework FoundationModels',g)
        self.assertIn('IPHONEOS_DEPLOYMENT_TARGET=16.0',g)
if __name__=="__main__":unittest.main(verbosity=2)
