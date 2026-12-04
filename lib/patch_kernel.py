#!/usr/bin/env python3
"""
Kernelcache patcher for iPhone 3GS (iPhone2,1 / n88ap) iOS 4.0 beta 1 (8A230m).
Applies verified patches for:
  - AMFI::start() boot-arg gates (5 sites)
  - AMFI MAC policy callbacks (vnode_check_signature, cs_enforcement, run_invalid)
  - XNU cs_invalid_page and _PE_i_can_has_debugger
  - AppleImage3NORAccess IMG3 cert/tag/RSA checks (3 sites)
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


def main():
    parser = argparse.ArgumentParser(description="Patch kernelcache.release.n88")
    parser.add_argument("--profile", required=True, help="Path to firmware profile JSON")
    parser.add_argument("--ipsw-dir", required=True, help="Extracted stock IPSW directory")
    parser.add_argument("--out-dir", required=True, help="Staged custom IPSW directory")
    parser.add_argument("--work-dir", required=True, help="Temporary working directory")
    parser.add_argument("--xpwntool", required=True, help="Path to xpwntool binary")
    args = parser.parse_args()

    with open(args.profile, "r", encoding="utf-8") as f:
        profile = json.load(f)

    kc_dir = os.path.join(args.work_dir, "kernel")
    os.makedirs(kc_dir, exist_ok=True)

    kc_key_info = profile["keys"]["Kernelcache"]
    kc_cfg = profile["patches"]["kernelcache"]

    rel_path = kc_key_info["path"]
    iv = kc_key_info["iv"]
    key = kc_key_info["key"]

    src_img3 = os.path.join(args.ipsw_dir, rel_path)
    dst_img3 = os.path.join(args.out_dir, rel_path)
    raw_path = os.path.join(kc_dir, "kernelcache.raw")
    pat_path = os.path.join(kc_dir, "kernelcache.patched")
    ver_path = os.path.join(kc_dir, "kernelcache.verify.raw")

    print("[Kernel] Decrypting and LZSS-decompressing kernelcache...")
    run_cmd([args.xpwntool, src_img3, raw_path, "-k", key, "-iv", iv], "decrypt kernelcache")

    raw_data = open(raw_path, "rb").read()
    expected_sz = kc_cfg["expected_raw_size"]
    if len(raw_data) != expected_sz:
        raise ValueError(f"kernelcache: expected raw size {expected_sz}, got {len(raw_data)}")

    buf = bytearray(raw_data)
    for entry in kc_cfg["entries"]:
        off = parse_hex_int(entry["offset"])
        orig = bytes.fromhex(entry["orig"])
        patch = bytes.fromhex(entry["patch"])
        if len(orig) != len(patch):
            raise ValueError(f"kernelcache: patch length mismatch at {entry['offset']}")
        actual = bytes(buf[off : off + len(orig)])
        if actual != orig:
            raise ValueError(
                f"kernelcache: unexpected bytes at 0x{off:06x} ({entry.get('desc', '')}): "
                f"expected {orig.hex()}, got {actual.hex()}"
            )
        buf[off : off + len(patch)] = patch
        print(f"  [PATCH] 0x{off:06x}: {entry['desc']}")

    patched_data = bytes(buf)
    with open(pat_path, "wb") as f:
        f.write(patched_data)

    print("[Kernel] Re-compressing (LZSS) and packing kernelcache IMG3...")
    run_cmd(
        [args.xpwntool, pat_path, dst_img3, "-t", src_img3, "-k", key, "-iv", iv],
        "pack kernelcache",
    )

    # Round-trip verification
    run_cmd([args.xpwntool, dst_img3, ver_path, "-k", key, "-iv", iv], "verify kernelcache")
    if open(ver_path, "rb").read() != patched_data:
        raise ValueError("kernelcache: round-trip verification mismatch!")
    os.remove(ver_path)

    print(
        f"[Kernel] Patched and round-trip verified ({len(kc_cfg['entries'])} patch sites, "
        f"{os.path.getsize(dst_img3)} bytes)."
    )


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        sys.exit(130)
