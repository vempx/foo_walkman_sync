"""Check the installed layout without launching foobar2000 or opening a device."""

import argparse
from pathlib import Path
import struct
from zipfile import ZipFile


parser = argparse.ArgumentParser()
parser.add_argument("arch", choices=("x64", "x86"), default="x64", nargs="?")
arch = parser.parse_args().arch
project = Path(__file__).resolve().parents[1]
output = project.parent / "build" / arch
foobox = project / "integrations/foobox"
prefix = "x64/" if arch == "x64" else ""
expected = {
    prefix + "foo_walkman_sync.dll": output / "foo_walkman_sync.dll",
    prefix + "foobox/install-foobox.ps1": foobox / "install-foobox.ps1",
    prefix + "foobox/foobox-menu.js": foobox / "foobox-menu.js",
}

with ZipFile(output / "foo_walkman_sync.fb2k-component") as package:
    if sorted(package.namelist()) != sorted(expected):
        raise SystemExit(f"Unexpected component contents: {package.namelist()}")
    for name, source in expected.items():
        data = package.read(name)
        if not data or data != source.read_bytes():
            raise SystemExit(f"Missing or stale package entry: {name}")
        if name.endswith(".dll"):
            pe = struct.unpack_from("<I", data, 0x3C)[0]
            signature, machine = struct.unpack_from("<4sH", data, pe)
            if signature != b"PE\0\0" or machine != {"x64": 0x8664, "x86": 0x14C}[arch]:
                raise SystemExit(f"Wrong DLL architecture for {arch}")
print(f"PASS Walkman {arch} DLL and both foobox scripts")
