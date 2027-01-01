"""Create a conventional, scriptless Rootless app package from an already signed app."""
import gzip
import io
import pathlib
import sys
import tarfile

APP = './var/jb/Applications/ActivityMonitorRootless.app'
CONTROL = (
    "Package: io.github.justintunsday.activitymonitor.rootless\n"
    "Name: Activity Monitor (Rootless)\n"
    "Version: 0.1.0-3\n"
    "Architecture: iphoneos-arm64\n"
    "Maintainer: Justintunsday\n"
    "Section: Utilities\n"
    "Description: Read-only device activity and authorized process statistics.\n"
).encode()

def info(name, directory=False, size=0, mode=0o644):
    entry=tarfile.TarInfo(name)
    entry.uid=entry.gid=entry.mtime=0
    entry.uname='root'
    entry.gname='wheel'
    entry.mode=0o755 if directory else mode
    entry.size=size
    if directory:
        entry.type=tarfile.DIRTYPE
    return entry

def compressed_tar(entries):
    stream=io.BytesIO()
    with tarfile.open(fileobj=stream,mode='w',format=tarfile.GNU_FORMAT) as archive:
        for entry,content in entries:
            archive.addfile(entry,io.BytesIO(content) if content is not None else None)
    return gzip.compress(stream.getvalue(),compresslevel=9,mtime=0)

def data_entries(app):
    # Do not supply directory metadata for existing shared /var/jb itself.
    yield info(APP,directory=True),None
    for path in sorted(app.rglob('*')):
        relative=path.relative_to(app).as_posix()
        destination=APP+'/'+relative
        if path.is_symlink():
            raise ValueError(f"Unexpected link in app bundle: {relative}")
        if path.is_dir():
            yield info(destination,directory=True),None
        elif path.is_file():
            content=path.read_bytes()
            mode=0o755 if relative=='ActivityMonitor' else 0o644
            yield info(destination,size=len(content),mode=mode),content
        else:
            raise ValueError(f"Unexpected file: {relative}")

def member(name, content):
    name=(name+'/').ljust(16)
    header=f'{name}{0:<12}{0:<6}{0:<6}{100644:<8}{len(content):<10}\x60\n'.encode('ascii')
    assert len(header)==60
    return header+content+(b'\n' if len(content)%2 else b'')

if __name__=='__main__':
    app=pathlib.Path(sys.argv[1])
    output=pathlib.Path(sys.argv[2])
    assert app.is_dir() and not app.is_symlink() and app.name=='ActivityMonitorRootless.app'
    control=compressed_tar([(info('./control',size=len(CONTROL)),CONTROL)])
    payload=compressed_tar(data_entries(app))
    output.write_bytes(b'!<arch>\n'+member('debian-binary',b'2.0\n')+
                       member('control.tar.gz',control)+member('data.tar.gz',payload))
