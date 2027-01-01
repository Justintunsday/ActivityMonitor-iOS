"""Verify a conventional Rootless archive and its independently signed app."""
import io
import pathlib
import sys
import tarfile
from package import clean_name,validate_bundle

magic=b"!<arch>\n"
blob=pathlib.Path(sys.argv[1]).read_bytes()
assert blob.startswith(magic)
off=len(magic); members={}
while off<len(blob):
    header=blob[off:off+60]
    assert len(header)==60 and header[-2:]==b"\x60\n"
    name=header[:16].decode('ascii').strip().rstrip('/')
    size=int(header[48:58])
    assert name not in members and 0<=size<=len(blob)-off-60
    members[name]=blob[off+60:off+60+size]
    off+=60+size+(size%2)
assert list(members)==["debian-binary","control.tar.gz","data.tar.gz"] and off==len(blob)
assert members["debian-binary"]==b"2.0\n"
with tarfile.open(fileobj=io.BytesIO(members["control.tar.gz"]),mode="r:gz") as control:
    entries=control.getmembers()
    assert len(entries)==1 and entries[0].name.lstrip("./")=="control" and entries[0].isfile()
    fields=dict(line.split(": ",1) for line in control.extractfile(entries[0]).read().decode().splitlines())
    assert fields["Package"]=="io.github.justintunsday.activitymonitor.rootless"
    assert fields["Version"]=="0.1.0-3" and fields["Architecture"]=="iphoneos-arm64"
    assert not set(fields)&{"Depends","Pre-Depends","Conflicts","Replaces"}
    print("PASS: standard Rootless control metadata; no maintainer scripts or dependency")
base="var/jb/Applications/ActivityMonitorRootless.app"
with tarfile.open(fileobj=io.BytesIO(members["data.tar.gz"]),mode="r:gz") as archive:
    records={}
    for entry in archive.getmembers():
        name=entry.name.removeprefix("./")
        clean_name(name)
        assert name==base or name.startswith(base+"/")
        assert name not in records and (entry.isdir() or entry.isfile()) and entry.mode & 0o7000==0
        records[name]=entry
    assert records[base].isdir()
    validate_bundle(lambda name: archive.extractfile(records[base+"/"+name]).read(),
                    lambda name: records[base+"/"+name].mode,rootless=True)
    print("PASS: all package files confined to independent Rootless app")
