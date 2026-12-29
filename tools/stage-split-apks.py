#!/usr/bin/env python3
"""Stage exactly three stand-alone APKs; validate the built files, not just their names."""
import argparse
import json
from pathlib import Path
import re
import shutil
import subprocess
import zipfile

# ELF class and e_machine, as defined for little-endian Android native libraries.
ABIS = {"arm64-v8a": (2, 183), "armeabi-v7a": (1, 40), "x86_64": (2, 62)}
ROOT = Path(__file__).resolve().parent.parent


def check_apk(path, abi, build_tools, identity, signer):
    with zipfile.ZipFile(path) as apk:
        libs = {i.filename for i in apk.infolist() if i.filename.startswith("lib/") and not i.is_dir()}
        abis = {n.split("/")[1] for n in libs}
        if abis != {abi} or not {f"lib/{abi}/libflutter.so", f"lib/{abi}/libapp.so"} <= libs:
            raise ValueError(f"{path.name}: expected Flutter libraries for {abi} only, got {abis}")
        for lib in sorted(n for n in libs if n.endswith(".so")):
            with apk.open(lib) as f:
                header = f.read(20)
            if (len(header) != 20 or header[:4] != b"\x7fELF" or header[5] != 1 or
                    (header[4], int.from_bytes(header[18:20], "little")) != ABIS[abi]):
                raise ValueError(f"{path.name}: invalid or wrong-architecture ELF in {lib}")

    badging = subprocess.check_output([build_tools / "aapt", "dump", "badging", path], text=True)
    pkg = next((line for line in badging.splitlines() if line.startswith("package: ")), "")
    manifest = dict(re.findall(r"(\w+)='([^']*)'", pkg))
    actual = tuple(manifest.get(k) for k in ("name", "versionName", "versionCode"))
    if actual != identity:
        raise ValueError(f"{path.name}: package/version {actual} != {identity}")
    if signer:
        report = subprocess.check_output(
            [build_tools / "apksigner", "verify", "--print-certs", path], text=True)
        fingerprints = re.findall(r"^Signer #\d+ certificate SHA-256 digest: ([\da-fA-F]{64})$", report, re.M)
        if [fp.lower() for fp in fingerprints] != [signer]:
            raise ValueError(f"{path.name}: not signed by the configured release certificate")


def stage(src, dest, build_tools, signer):
    want = {f"app-{abi}-release.apk" for abi in ABIS}
    actual = {p.name for p in src.glob("*.apk")}
    if actual != want:
        raise ValueError(f"Expected exactly {sorted(want)}; got {sorted(actual)}")
    if dest.exists() and any(dest.iterdir()):
        raise ValueError(f"Refusing to stage into non-empty directory: {dest}")

    version = re.search(r"^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$",
                        (ROOT / "app/pubspec.yaml").read_text(), re.M)
    package = json.loads((ROOT / "watch/src/manifest.json").read_text())["package"]
    identity = (package, version[1], version[2])
    for abi in ABIS:
        check_apk(src / f"app-{abi}-release.apk", abi, build_tools, identity, signer)

    dest.mkdir(parents=True, exist_ok=True)
    suffix = "signed" if signer else "unsigned"
    for abi in ABIS:
        out = dest / f"bandai-android-{abi}-{suffix}.apk"
        shutil.copyfile(src / f"app-{abi}-release.apk", out)
        print(f"{out.name}: {out.stat().st_size:,} bytes, {abi}, {identity}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("src", type=Path)
    parser.add_argument("dest", type=Path)
    parser.add_argument("build_tools", type=Path)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--unsigned-ci", action="store_true")
    mode.add_argument("--signer-sha256")
    args = parser.parse_args()
    signer = args.signer_sha256
    if signer is not None:
        signer = signer.lower().replace(":", "")
        if not re.fullmatch(r"[\da-f]{64}", signer):
            parser.error("expected the release certificate SHA-256 fingerprint")
    stage(args.src, args.dest, args.build_tools, signer)
