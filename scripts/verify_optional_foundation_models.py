#!/usr/bin/env python3
"""Fail closed if the iOS 16 app strongly links the optional iOS 26 framework."""
import pathlib, struct, sys

def verify(data):
    magic, cpu, _, filetype, count, size, _, _ = struct.unpack_from("<8I", data)
    assert magic == 0xFEEDFACF and cpu == 0x0100000C and filetype == 2, "expected ARM64 executable"
    assert 32 + size <= len(data)
    dylibs, versions = [], []
    pos = 32
    for _ in range(count):
        cmd, n = struct.unpack_from("<II", data, pos)
        assert n >= 8 and pos + n <= 32 + size
        if cmd in (0xC, 0x80000018, 0x8000001F, 0x20, 0x80000023):
            at, = struct.unpack_from("<I", data, pos + 8)
            assert 24 <= at < n
            path = data[pos+at:pos+n].split(b"\0", 1)[0].decode("utf-8")
            if "foundationmodels" in path.lower():
                dylibs.append((cmd, path))
        if cmd == 0x32:
            versions.append(struct.unpack_from("<6I", data, pos))
        pos += n
    assert pos == 32 + size
    assert any(v[2] == 2 and v[3] == 0x100000 for v in versions), "expected iPhoneOS min16"
    assert any(c == 0x80000018 and path.endswith("FoundationModels.framework/FoundationModels") for c, path in dylibs), "FoundationModels framework must be weak-linked"
    assert all(c == 0x80000018 for c, _ in dylibs), "strong optional model dependency"
    return dylibs

if __name__ == "__main__":
    print("OPTIONAL_FOUNDATION_MODELS_WEAK_LINK_PASS", verify(pathlib.Path(sys.argv[1]).read_bytes()))
