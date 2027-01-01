"""Check actual archives, not a staging directory. A device bundle cannot be a simulator or a privileged app."""
import plistlib
import struct
import sys
import zipfile
from pathlib import PurePosixPath

BUILD="3"
BUNDLE="io.github.justintunsday.ActivityMonitor"
ROOTLESS_BUNDLE=BUNDLE+".rootless"

def validate_bundle(read,mode,rootless=False):
    info=plistlib.loads(read("Info.plist"))
    assert info["CFBundleVersion"]==BUILD
    assert info["MinimumOSVersion"]=="16.0" and info["CFBundleExecutable"]=="ActivityMonitor"
    assert info["CFBundleIdentifier"]==(ROOTLESS_BUNDLE if rootless else BUNDLE)
    if rootless:
        assert info["CFBundleDisplayName"]=="活动监视器 JB"
        assert info["CFBundleName"]=="ActivityMonitorRootless"
    assert not plistlib.loads(read("PrivacyInfo.xcprivacy"))["NSPrivacyTracking"]
    for point in (29,40,60):
        for factor in (2,3):
            icon=read("Activity%d@%dx.png"%(point,factor))
            assert icon.startswith(b"\x89PNG\r\n\x1a\n")
            assert struct.unpack(">II",icon[16:24])==(point*factor,)*2
    assert mode("ActivityMonitor") & 0o111
    blob=read("ActivityMonitor")
    assert b"AMSmoke.json" not in blob and b"-AMSmoke" not in blob and b"fixture-jetsam" not in blob
    magic,arch,_,kind,ncmds=struct.unpack_from("<5I",blob)
    assert magic==0xfeedfacf and arch==0x100000c and kind==2
    offset=32; commands=set(); signature=None
    for _ in range(ncmds):
        cmd,size=struct.unpack_from("<II",blob,offset)
        assert 8<=size<=len(blob)-offset
        if cmd==0x32:
            platform,minimum=struct.unpack_from("<II",blob,offset+8)
            assert platform==2 and minimum==16<<16
        if cmd==0x1d:
            signature=struct.unpack_from("<II",blob,offset+8)
        commands.add(cmd); offset+=size
    assert {0x32,0x1d}.issubset(commands)
    start,length=signature
    assert 12<=length and start+length<=len(blob)
    magic,size,count=struct.unpack_from(">III",blob,start)
    assert magic==0xfade0cc0 and 12+8*count<=size<=length
    types=set()
    for i in range(count):
        slot,where=struct.unpack_from(">II",blob,start+12+i*8)
        assert where<size-7
        types.add(slot)
        # XML and DER entitlements are not included in either app.
        assert slot not in (5,7)
        if slot==0:
            codemagic,codelength,version,flags=struct.unpack_from(">IIII",blob,start+where)
            assert codemagic==0xfade0c02 and codelength>=16 and where+codelength<=size
            assert flags&2 # CS_ADHOC
    assert 0 in types
    print("PASS: arm64, iOS 16, ad hoc app, no entitlement blobs, icons and no test fixtures")

def clean_name(name):
    path=PurePosixPath(name)
    assert not path.is_absolute() and ".." not in path.parts
    assert not name.endswith((".dylib",".framework/",".mobileprovision",".xpc/",".inc",".m"))

if __name__=="__main__":
    base="Payload/ActivityMonitor.app/"
    with zipfile.ZipFile(sys.argv[1]) as archive:
        assert archive.testzip() is None
        assert len(archive.namelist())==len(set(archive.namelist()))
        for path in archive.namelist():
            assert path=="Payload/" or path.startswith(base)
            clean_name(path)
        validate_bundle(lambda name: archive.read(base+name),
                        lambda name: archive.getinfo(base+name).external_attr>>16)
