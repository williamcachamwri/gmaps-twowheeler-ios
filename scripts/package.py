#!/usr/bin/env python3
"""
Injects GMapsMoto.dylib (@rpath/GMapsMoto.dylib) into a decrypted Google Maps
iOS IPA, copies the dylib into Payload/maps.app/Frameworks/, ad-hoc signs the
bundle, and writes a CRC-verified IPA.
"""

import argparse
import hashlib
import os
import plistlib
import shutil
import struct
import subprocess
import tempfile
import zipfile

LC_LOAD_DYLIB = 0xC
LC_SEGMENT_64 = 0x19
MH_MAGIC_64 = 0xFEEDFACF


def sha256_file(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def inject_lc_load_dylib(macho_path: str, dylib_install_name: str) -> None:
    with open(macho_path, "rb") as f:
        data = bytearray(f.read())

    magic, _, _, _, ncmds, sizeofcmds, _, _ = struct.unpack_from("<IIIIIIII", data, 0)
    if magic != MH_MAGIC_64:
        raise ValueError(f"Expected 64-bit Mach-O, got {magic:#x}")

    off = 32
    min_sect_off = len(data)
    already_present = False
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", data, off)
        if cmd == LC_LOAD_DYLIB:
            name_off = struct.unpack_from("<I", data, off + 8)[0]
            end = data.find(b"\x00", off + name_off, off + cmdsize)
            if end == -1:
                end = off + cmdsize
            existing = data[off + name_off : end].decode("utf-8", "replace")
            if existing == dylib_install_name:
                already_present = True
        elif cmd == LC_SEGMENT_64:
            _, _, _, _, _, _, _, nsects, _ = struct.unpack_from(
                "<16sQQQQIIII", data, off + 8
            )
            so = off + 72
            for _ in range(nsects):
                _, _, _, _, sfileoff = struct.unpack_from("<16s16sQQI", data, so)
                if 0 < sfileoff < min_sect_off:
                    min_sect_off = sfileoff
                so += 80
        off += cmdsize

    if already_present:
        print(f"  [skip] {dylib_install_name} already linked in {macho_path}")
        return

    name_bytes = dylib_install_name.encode("utf-8") + b"\x00"
    raw_len = 24 + len(name_bytes)
    cmdsize = (raw_len + 7) & ~7
    pad = cmdsize - raw_len

    header_end = 32 + sizeofcmds
    if header_end + cmdsize > min_sect_off:
        raise RuntimeError(
            f"Not enough header padding: need {cmdsize}, have {min_sect_off - header_end}"
        )

    if any(b != 0 for b in data[header_end : header_end + cmdsize]):
        raise RuntimeError("Header padding bytes are unexpectedly non-zero")

    lc_bytes = (
        struct.pack("<IIIIII", LC_LOAD_DYLIB, cmdsize, 24, 2, 0x00010000, 0x00010000)
        + name_bytes
        + (b"\x00" * pad)
    )
    data[header_end : header_end + cmdsize] = lc_bytes
    struct.pack_into("<II", data, 16, ncmds + 1, sizeofcmds + cmdsize)

    with open(macho_path, "wb") as f:
        f.write(data)
    print(f"  [ok] Injected LC_LOAD_DYLIB {dylib_install_name} (+{cmdsize} bytes)")


def run(cmd: list[str]) -> str:
    res = subprocess.run(cmd, check=True, text=True, capture_output=True)
    return res.stdout + res.stderr


def enable_ios26_liquid_glass_plist(info_plist_path: str) -> None:
    with open(info_plist_path, "rb") as f:
        plist = plistlib.load(f)
    if plist.get("UIDesignRequiresCompatibility") is not False:
        plist["UIDesignRequiresCompatibility"] = False
        with open(info_plist_path, "wb") as f:
            plistlib.dump(plist, f, fmt=plistlib.FMT_BINARY)
        print("  [ok] Set UIDesignRequiresCompatibility = false in Info.plist (enables native iOS 26/27 Liquid Glass)")
    else:
        print("  [skip] UIDesignRequiresCompatibility already false")


def main() -> int:
    root_dir = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    parser = argparse.ArgumentParser(
        description="Inject GMapsMoto.dylib into a decrypted Google Maps iOS IPA."
    )
    parser.add_argument("--ipa", required=True, help="Path to decrypted Google Maps .ipa")
    parser.add_argument(
        "--dylib",
        default=os.path.join(root_dir, "dist", "GMapsMoto.dylib"),
        help="Path to compiled GMapsMoto.dylib",
    )
    parser.add_argument(
        "--output",
        default=os.path.join(root_dir, "dist", "GoogleMaps-TwoWheeler-VN.ipa"),
        help="Output path for the patched .ipa",
    )
    parser.add_argument(
        "--keep-legacy-ui",
        action="store_true",
        help="Do not disable UIDesignRequiresCompatibility in Info.plist",
    )
    args = parser.parse_args()

    src_ipa = os.path.abspath(args.ipa)
    dylib_path = os.path.abspath(args.dylib)
    out_ipa = os.path.abspath(args.output)

    with tempfile.TemporaryDirectory(prefix="gmaps_moto_stage_") as stage_dir:
        print(f"==> Extracting {src_ipa} (preserving permissions & symlinks)")
        run(["/usr/bin/unzip", "-q", src_ipa, "-d", stage_dir])

        app_dir = os.path.join(stage_dir, "Payload", "maps.app")
        bin_path = os.path.join(app_dir, "maps")
        fw_dir = os.path.join(app_dir, "Frameworks")
        os.makedirs(fw_dir, exist_ok=True)
        dst_dylib = os.path.join(fw_dir, "GMapsMoto.dylib")

        print("==> Copying GMapsMoto.dylib into Payload/maps.app/Frameworks/")
        shutil.copy2(dylib_path, dst_dylib)
        os.chmod(dst_dylib, 0o755)

        print("==> Injecting LC_LOAD_DYLIB into Payload/maps.app/maps")
        inject_lc_load_dylib(bin_path, "@rpath/GMapsMoto.dylib")
        os.chmod(bin_path, 0o755)

        if not args.keep_legacy_ui:
            print("==> Opting Payload/maps.app/Info.plist into native iOS 26/27 Liquid Glass")
            enable_ios26_liquid_glass_plist(os.path.join(app_dir, "Info.plist"))

        print("==> Re-signing GMapsMoto.dylib and Payload/maps.app (ad-hoc)")
        run(["codesign", "--force", "--sign", "-", dst_dylib])
        run(["codesign", "--force", "--sign", "-", app_dir])

        print("==> Verifying codesign & otool -L")
        run(["codesign", "--verify", "--strict", dst_dylib])
        run(["codesign", "--verify", "--strict", app_dir])
        otool_out = run(["otool", "-L", bin_path])
        if "@rpath/GMapsMoto.dylib" not in otool_out:
            raise RuntimeError("@rpath/GMapsMoto.dylib missing from otool -L output!")
        print("  [ok] otool -L confirmed @rpath/GMapsMoto.dylib")

        os.makedirs(os.path.dirname(out_ipa), exist_ok=True)
        if os.path.exists(out_ipa):
            os.remove(out_ipa)

        print(f"==> Zipping {out_ipa} (preserving permissions & symlinks)")
        subprocess.run(
            ["/usr/bin/zip", "-qr", "-y", out_ipa, "Payload"],
            cwd=stage_dir,
            check=True,
        )

    print("==> Verifying ZIP CRC integrity")
    with zipfile.ZipFile(out_ipa, "r") as zcheck:
        bad = zcheck.testzip()
        if bad is not None:
            raise RuntimeError(f"ZIP CRC failed on member: {bad}")
        names = zcheck.namelist()
        if "Payload/maps.app/Frameworks/GMapsMoto.dylib" not in names:
            raise RuntimeError("GMapsMoto.dylib missing from packaged IPA")
        file_count = len(names)
    print(f"  [ok] ZIP CRC passed ({file_count} entries)")

    size_mb = os.path.getsize(out_ipa) / (1024 * 1024)
    digest = sha256_file(out_ipa)
    print(f"  [ok] Packaged IPA: {out_ipa} ({size_mb:.2f} MB)")
    print(f"  [ok] SHA-256: {digest}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
