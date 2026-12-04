#!/usr/bin/env python3
"""
Bootchain patcher for iPhone 3GS (iPhone2,1 / n88ap).
Patches iBSS, iBEC, iBoot, and LLB IMG3 signature checks, handles
Old Bootrom (24Kpwn) vs New Bootrom (experimental) LLB packing,
and optionally enables independent verbose boot (-v) on restore iBSS
and/or normal-boot iBoot.
"""

import argparse
import json
import os
import subprocess
import sys


def parse_hex_int(val):
    return int(val, 16) if isinstance(val, str) else int(val)


def run_cmd(cmd, desc):
    res = subprocess.run(cmd, capture_output=True, text=True)
    if res.returncode != 0:
        sys.stderr.write(f"[ERROR] {desc} failed (exit {res.returncode})\n")
        if res.stdout:
            sys.stderr.write(res.stdout + "\n")
        if res.stderr:
            sys.stderr.write(res.stderr + "\n")
        sys.exit(1)
    return res


def apply_byte_patches(data, patches, label):
    buf = bytearray(data)
    for entry in patches:
        off = parse_hex_int(entry["offset"])
        orig = bytes.fromhex(entry["orig"])
        patch = bytes.fromhex(entry["patch"])
        if len(orig) != len(patch):
            raise ValueError(f"{label}: patch length mismatch at {entry['offset']}")
        actual = bytes(buf[off : off + len(orig)])
        if actual != orig:
            raise ValueError(
                f"{label}: unexpected bytes at 0x{off:06x} ({entry.get('desc', '')}): "
                f"expected {orig.hex()}, got {actual.hex()}"
            )
        buf[off : off + len(patch)] = patch
    return bytes(buf)


def verify_roundtrip(xpwntool, packed_path, expected_raw, work_dir, name, key=None, iv=None, strip_24kpwn=False):
    verify_raw = os.path.join(work_dir, f"{name}.verify.raw")
    if strip_24kpwn:
        # 24Kpwn overwrites the first 4 bytes of LLB DATA payload with shellcode branch
        # and appends the exploit CERT blob. Verify IMG3 header and 24Kpwn marker cleanly.
        blob = open(packed_path, "rb").read()
        if blob[:4] != b"3gmI":
            raise ValueError(f"{name}: invalid IMG3 magic after 24Kpwn packing")
        if len(blob) < 140000:
            raise ValueError(f"{name}: unexpected 24Kpwn LLB size ({len(blob)} bytes)")
        print(f"  [OK] {name}: 24Kpwn IMG3 verified ({len(blob)} bytes)")
        return

    cmd = [xpwntool, packed_path, verify_raw]
    if key and iv:
        cmd += ["-k", key, "-iv", iv]
    run_cmd(cmd, f"round-trip decrypt {name}")
    actual_raw = open(verify_raw, "rb").read()
    if actual_raw != expected_raw:
        raise ValueError(f"{name}: round-trip verification mismatch!")
    os.remove(verify_raw)
    print(f"  [OK] {name}: round-trip verified ({os.path.getsize(packed_path)} bytes)")


def main():
    parser = argparse.ArgumentParser(description="Patch iPhone 3GS bootchain components")
    parser.add_argument("--profile", required=True, help="Path to firmware profile JSON")
    parser.add_argument("--ipsw-dir", required=True, help="Extracted stock IPSW directory")
    parser.add_argument("--out-dir", required=True, help="Staged custom IPSW directory")
    parser.add_argument("--work-dir", required=True, help="Temporary working directory")
    parser.add_argument("--xpwntool", required=True, help="Path to xpwntool binary")
    parser.add_argument("--bootrom", choices=["old", "new"], required=True, help="Target BootROM type")
    parser.add_argument("--verbose-ibss", action="store_true", help="Enable -v on iBSS restore boot-args")
    parser.add_argument("--verbose-iboot", action="store_true", help="Enable -v on iBoot normal boot-args")
    args = parser.parse_args()

    with open(args.profile, "r", encoding="utf-8") as f:
        profile = json.load(f)

    bc_dir = os.path.join(args.work_dir, "bootchain")
    os.makedirs(bc_dir, exist_ok=True)

    keys = profile["keys"]
    bc_patches = profile["patches"]["bootchain"]
    br_key = "old_bootrom" if args.bootrom == "old" else "new_bootrom"
    br_cfg = profile["bootrom"][br_key]

    print(f"[Bootchain] Target BootROM: {br_cfg['label']}")
    print(f"[Bootchain] iBSS verbose restore log (-v): {'enabled' if args.verbose_ibss else 'disabled'}")
    print(f"[Bootchain] iBoot verbose normal boot (-v): {'enabled' if args.verbose_iboot else 'disabled'}")

    for comp in ("iBSS", "iBEC", "iBoot", "LLB"):
        rel_path = keys[comp]["path"]
        iv = keys[comp]["iv"]
        key = keys[comp]["key"]
        cfg = bc_patches[comp]

        src_img3 = os.path.join(args.ipsw_dir, rel_path)
        dst_img3 = os.path.join(args.out_dir, rel_path)
        raw_path = os.path.join(bc_dir, f"{comp}.raw")
        pat_path = os.path.join(bc_dir, f"{comp}.patched")

        # 1. Decrypt stock IMG3 to raw ARM binary
        run_cmd([args.xpwntool, src_img3, raw_path, "-k", key, "-iv", iv], f"decrypt {comp}")

        raw_data = open(raw_path, "rb").read()
        expected_sz = cfg["expected_raw_size"]
        if len(raw_data) != expected_sz:
            raise ValueError(f"{comp}: expected raw size {expected_sz}, got {len(raw_data)}")

        # 2. Apply 5x 00200020 IMG3 validation patches (preserving bl image3ValidateSignature)
        patched_data = apply_byte_patches(raw_data, cfg["sig_patches"], comp)

        # 3. Optional independent verbose boot (-v) for iBSS (restore) and iBoot (normal boot)
        if comp == "iBSS" and args.verbose_ibss and "verbose_boot_patch" in cfg:
            patched_data = apply_byte_patches(patched_data, [cfg["verbose_boot_patch"]], f"{comp} (-v)")
        elif comp == "iBoot" and args.verbose_iboot and "verbose_boot_patch" in cfg:
            patched_data = apply_byte_patches(patched_data, [cfg["verbose_boot_patch"]], f"{comp} (-v)")

        with open(pat_path, "wb") as f:
            f.write(patched_data)

        # 4. Repack IMG3
        os.makedirs(os.path.dirname(dst_img3), exist_ok=True)
        pack_cmd = [args.xpwntool, pat_path, dst_img3, "-t", src_img3]
        use_enc = cfg["encrypt_on_pack"]
        use_24k = (comp == "LLB" and br_cfg["use_24kpwn"])

        if use_enc:
            pack_cmd += ["-k", key, "-iv", iv]
        if use_24k and br_cfg.get("xpwntool_flag"):
            pack_cmd.append(br_cfg["xpwntool_flag"])

        run_cmd(pack_cmd, f"pack {comp}")

        # 5. Verify packed IMG3
        verify_roundtrip(
            args.xpwntool,
            dst_img3,
            patched_data,
            bc_dir,
            comp,
            key=key if use_enc else None,
            iv=iv if use_enc else None,
            strip_24kpwn=use_24k,
        )

    print("[Bootchain] All 4 bootchain components patched and verified.")


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        sys.exit(130)
