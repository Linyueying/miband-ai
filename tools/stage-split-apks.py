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


def verified_signer_fingerprint(report):
    # Android Build Tools 37 changed the label for plain V3.0 signatures.
    # Require exactly one signer and exactly one recognized certificate. Do not
    # silently accept rotation, a source stamp, or an unknown/new report format.
    if re.findall(r"^Number of signers: ([0-9]+)$", report, re.M) != ["1"]:
        raise ValueError("Expected exactly one verified APK signer")
    cert_lines = [line for line in report.splitlines() if "certificate SHA-256 digest:" in line]
    if len(cert_lines) != 1:
        raise ValueError("Expected exactly one verified APK signer certificate")
    cert = re.fullmatch(r"(?:Signer #1|V3\.0 Signer:) certificate SHA-256 digest: ([0-9a-fA-F]{64})",
                        cert_lines[0])
    if cert is None:
        raise ValueError("Unrecognized APK signer certificate report")
    return cert[1].lower()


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
            [build_tools / "apksigner", "verify", "--verbose", "--print-certs", path], text=True)
        fingerprint = verified_signer_fingerprint(report)
        if fingerprint != signer:
            raise ValueError(f"{path.name}: not signed by the configured release certificate "
                             f"(expected SHA-256 {signer}, verified SHA-256 {fingerprint})")
        print(f"{path.name}: verified one APK signer, SHA-256 {fingerprint}")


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
