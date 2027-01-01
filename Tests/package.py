"""Check the delivered IPA itself, not a staging directory."""
import plistlib
import struct
import sys
import zipfile
from pathlib import PurePosixPath

base = "Payload/ActivityMonitor.app/"
with zipfile.ZipFile(sys.argv[1]) as z:
    assert z.testzip() is None
    assert len(z.namelist()) == len(set(z.namelist()))
    for path in z.namelist():
        assert path == "Payload/" or path.startswith(base)
        assert ".." not in PurePosixPath(path).parts
        assert not path.endswith((".dylib", ".framework/", ".mobileprovision", ".xpc/", ".inc", ".m"))
    info = plistlib.loads(z.read(base + "Info.plist"))
    assert info["CFBundleVersion"] == "2"
    assert info["MinimumOSVersion"] == "16.0" and info["CFBundleExecutable"] == "ActivityMonitor"
    assert info["CFBundleIdentifier"] == "io.github.justintunsday.ActivityMonitor"
    assert not plistlib.loads(z.read(base + "PrivacyInfo.xcprivacy"))["NSPrivacyTracking"]
    for point in (29,40,60):
        for factor in (2,3):
            icon = z.read(base + "Activity%d@%dx.png" % (point,factor))
            assert icon.startswith(b"\x89PNG\r\n\x1a\n")
            assert struct.unpack(">II", icon[16:24]) == (point*factor,)*2
    executable = base + info["CFBundleExecutable"]
    assert (z.getinfo(executable).external_attr >> 16) & 0o111
    blob = z.read(executable)
    assert b"-AMSmoke" not in blob and b"AMSmoke.json" not in blob
    magic, arch, _, kind, ncmds = struct.unpack_from("<5I", blob)
    assert magic == 0xfeedfacf and arch == 0x100000c and kind == 2
    offset = 32
    commands = set()
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", blob, offset)
        assert 8 <= size <= len(blob)-offset
        if cmd == 0x32:
            platform, minimum = struct.unpack_from("<II", blob, offset+8)
            assert platform == 2 and minimum == 16 << 16
        commands.add(cmd)
        offset += size
    assert {0x32,0x1d}.issubset(commands)
    print("PASS: device Mach-O, iOS 16, app metadata, signing command, icons and no smoke hooks")
