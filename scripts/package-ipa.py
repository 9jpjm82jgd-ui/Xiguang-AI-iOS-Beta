#!/usr/bin/env python3
"""Write a standard unsigned IPA with an early, XML main manifest."""
import hashlib
import plistlib
import stat
import sys
import zipfile
from pathlib import Path

app = Path(sys.argv[1])
out = Path(sys.argv[2])
prefix = f"Payload/{app.name}"
manifest = f"{prefix}/Info.plist"
plist = plistlib.loads((app / "Info.plist").read_bytes())
exe = plist["CFBundleExecutable"]
assert app.suffix == ".app" and "/" not in exe
assert plist["CFBundlePackageType"] == "APPL"
assert "iPhoneOS" in plist["CFBundleSupportedPlatforms"]
assert plist["CFBundleIdentifier"] and plist["CFBundleVersion"]
assert (app / exe).is_file()
assert (app / exe).stat().st_mode & stat.S_IXUSR
# Older importers may not parse binary plists or may scan only early entries.
(app / "Info.plist").write_bytes(plistlib.dumps(plist, fmt=plistlib.FMT_XML, sort_keys=False))

with zipfile.ZipFile(out, "w", compression=zipfile.ZIP_DEFLATED,
                     compresslevel=6, allowZip64=False) as archive:
    # Explicit parent directory entries; main manifest must be the first file.
    for folder in ("Payload/", prefix + "/"):
        entry = zipfile.ZipInfo(folder)
        entry.create_system = 3
        entry.external_attr = ((stat.S_IFDIR | 0o755) << 16) | 0x10
        archive.writestr(entry, b"")
    archive.write(app / "Info.plist", manifest, compress_type=zipfile.ZIP_STORED)
    for path in sorted(app.rglob("*")):
        if path == app / "Info.plist":
            continue
        if path.is_symlink():
            raise ValueError(f"Unexpected symlink in app: {path}")
        if path.name in (".DS_Store", "__MACOSX"):
            continue
        archive.write(path, f"{prefix}/{path.relative_to(app).as_posix()}")

with zipfile.ZipFile(out) as archive:
    assert archive.testzip() is None
    entries = archive.infolist()
    names = archive.namelist()
    assert len(names) == len(set(names))
    assert all(n == "Payload/" or n == prefix + "/" or n.startswith(prefix + "/") for n in names)
    assert [i.filename for i in entries if not i.is_dir()][0] == manifest
    assert [n for n in names if n.startswith("Payload/") and n.count("/") == 2 and n.endswith(".app/Info.plist")] == [manifest]
    assert archive.getinfo(manifest).compress_type == zipfile.ZIP_STORED
    assert archive.read(manifest).startswith(b"<?xml")
    assert plistlib.loads(archive.read(manifest)) == plist
    assert archive.getinfo(f"{prefix}/{exe}").file_size > 0
    assert archive.getinfo(f"{prefix}/{exe}").external_attr >> 16 & stat.S_IXUSR
    assert all(not (i.flag_bits & 9) for i in entries)
print(f"Verified IPA: {manifest}, {plist['CFBundleIdentifier']}, "
      f"{plist['CFBundleShortVersionString']} ({plist['CFBundleVersion']})")
print(f"SHA-256: {hashlib.sha256(out.read_bytes()).hexdigest()}")
