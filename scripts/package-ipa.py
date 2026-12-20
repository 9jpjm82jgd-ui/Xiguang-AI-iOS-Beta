#!/usr/bin/env python3
"""Write a standard unsigned IPA with an early, XML main manifest."""
import hashlib
import plistlib
import stat
import sys
import zipfile
from pathlib import Path

def require(condition, message):
    if not condition:
        raise ValueError(message)


app = Path(sys.argv[1])
out = Path(sys.argv[2])
prefix = f"Payload/{app.name}"
manifest = f"{prefix}/Info.plist"
plist = plistlib.loads((app / "Info.plist").read_bytes())
exe = plist["CFBundleExecutable"]
require(app.suffix == ".app" and "/" not in exe, f"Invalid app bundle or executable: {app}, {exe}")
require(plist["CFBundlePackageType"] == "APPL", f"Unexpected CFBundlePackageType: {plist['CFBundlePackageType']}")
require("iPhoneOS" in plist["CFBundleSupportedPlatforms"], "CFBundleSupportedPlatforms missing iPhoneOS")
require(plist["CFBundleIdentifier"] and plist["CFBundleVersion"], "Missing CFBundleIdentifier or CFBundleVersion")
require((app / exe).is_file(), f"Missing executable file: {app / exe}")
require((app / exe).stat().st_mode & stat.S_IXUSR, f"Executable is not user-executable: {app / exe}")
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
        rel = path.relative_to(app)
        if any(part in (".DS_Store", "__MACOSX") for part in rel.parts):
            continue
        archive.write(path, f"{prefix}/{rel.as_posix()}")

with zipfile.ZipFile(out) as archive:
    require(archive.testzip() is None, "IPA archive failed CRC check")
    entries = archive.infolist()
    names = archive.namelist()
    require(len(names) == len(set(names)), "IPA archive contains duplicate entries")
    require(all(n == "Payload/" or n == prefix + "/" or n.startswith(prefix + "/") for n in names),
            "IPA archive contains unexpected entry outside Payload")
    require([i.filename for i in entries if not i.is_dir()][0] == manifest,
            f"First file entry must be {manifest}")
    require([n for n in names if n.startswith("Payload/") and n.count("/") == 2 and n.endswith(".app/Info.plist")] == [manifest],
            "IPA archive must contain exactly one top-level Info.plist")
    require(archive.getinfo(manifest).compress_type == zipfile.ZIP_STORED,
            "Info.plist must be stored uncompressed")
    require(archive.read(manifest).startswith(b"<?xml"), "Info.plist must be XML")
    require(plistlib.loads(archive.read(manifest)) == plist, "Info.plist round-trip mismatch")
    require(archive.getinfo(f"{prefix}/{exe}").file_size > 0, "Executable file is empty")
    require(archive.getinfo(f"{prefix}/{exe}").external_attr >> 16 & stat.S_IXUSR,
            "Executable archive entry missing execute permission")
    require(all(not (i.flag_bits & 9) for i in entries), "IPA archive entries must not be encrypted or use data descriptors")
print(f"Verified IPA: {manifest}, {plist['CFBundleIdentifier']}, "
      f"{plist['CFBundleShortVersionString']} ({plist['CFBundleVersion']})")
print(f"SHA-256: {hashlib.sha256(out.read_bytes()).hexdigest()}")
