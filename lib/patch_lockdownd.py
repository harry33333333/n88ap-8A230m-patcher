#!/usr/bin/env python3
"""
Lockdownd reconstructor using official iOS 4.0 GM (8A293) IPSW + bsdiff patch.
Decrypts the 8A293 RootFS, extracts stock /usr/libexec/lockdownd, applies
patches/lockdownd_8A293.bsdiff via /usr/bin/bspatch, and verifies exact SHA-256
output (preserving native iOS 4.0 CodeDirectory ver=0x20100 without modern ldid).
"""

import argparse
import hashlib
import json
import os
import subprocess
import sys
import zipfile


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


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
    parser = argparse.ArgumentParser(description="Reconstruct hacktivated 8A293 lockdownd via bsdiff")
    parser.add_argument("--profile", required=True, help="Path to firmware profile JSON")
    parser.add_argument("--donor-ipsw", required=True, help="Path to stock 8A293 IPSW")
    parser.add_argument("--project-dir", required=True, help="Project root directory")
    parser.add_argument("--work-dir", required=True, help="Temporary working directory")
    parser.add_argument("--dmg", required=True, help="Path to dmg binary")
    parser.add_argument("--hfsplus", required=True, help="Path to hfsplus binary")
    parser.add_argument("--output", required=True, help="Output path for reconstructed lockdownd")
    args = parser.parse_args()

    with open(args.profile, "r", encoding="utf-8") as f:
        profile = json.load(f)

    donor_cfg = profile["source_ipsws"]["donor_lockdownd"]
    rootfs_name = donor_cfg["rootfs"]["filename"]
    rootfs_key = donor_cfg["rootfs"]["key"]
    ld_cfg = donor_cfg["lockdownd"]

    ld_dir = os.path.join(args.work_dir, "lockdownd_donor")
    os.makedirs(ld_dir, exist_ok=True)

    enc_dmg = os.path.join(ld_dir, rootfs_name)
    dec_dmg = os.path.join(ld_dir, "donor_rootfs.dec.dmg")
    orig_ld = os.path.join(ld_dir, "lockdownd.orig")
    patch_file = os.path.join(args.project_dir, ld_cfg["bsdiff_patch"])

    if not os.path.isfile(patch_file):
        raise FileNotFoundError(f"Missing bsdiff patch: {patch_file}")

    print(f"[Lockdownd] Extracting {rootfs_name} from official 8A293 IPSW...")
    with zipfile.ZipFile(args.donor_ipsw, "r") as zf:
        if rootfs_name not in zf.namelist():
            raise ValueError(f"Donor IPSW does not contain {rootfs_name}")
        with zf.open(rootfs_name, "r") as src, open(enc_dmg, "wb") as dst:
            while True:
                chunk = src.read(4 * 1024 * 1024)
                if not chunk:
                    break
                dst.write(chunk)

    print("[Lockdownd] Decrypting 8A293 RootFS...")
    run_cmd([args.dmg, "extract", enc_dmg, dec_dmg, "-k", rootfs_key], "decrypt 8A293 RootFS")
    os.remove(enc_dmg)

    print(f"[Lockdownd] Extracting stock {ld_cfg['rootfs_path']}...")
    run_cmd([args.hfsplus, dec_dmg, "extract", ld_cfg["rootfs_path"], orig_ld], "extract stock lockdownd")
    os.remove(dec_dmg)

    actual_orig_sha = sha256_file(orig_ld)
    if actual_orig_sha != ld_cfg["orig_sha256"]:
        raise ValueError(
            f"Stock 8A293 lockdownd SHA-256 mismatch: expected {ld_cfg['orig_sha256']}, "
            f"got {actual_orig_sha}"
        )
    print(f"  [OK] Stock 8A293 lockdownd verified (SHA-256: {actual_orig_sha[:16]}...)")

    print(f"[Lockdownd] Applying bsdiff patch ({ld_cfg['bsdiff_patch']})...")
    run_cmd(["/usr/bin/bspatch", orig_ld, args.output, patch_file], "apply lockdownd bsdiff")

    actual_pat_sha = sha256_file(args.output)
    actual_sz = os.path.getsize(args.output)
    if actual_sz != ld_cfg["expected_size"]:
        raise ValueError(
            f"Reconstructed lockdownd size mismatch: expected {ld_cfg['expected_size']}, got {actual_sz}"
        )
    if actual_pat_sha != ld_cfg["patched_sha256"]:
        raise ValueError(
            f"Reconstructed lockdownd SHA-256 mismatch: expected {ld_cfg['patched_sha256']}, "
            f"got {actual_pat_sha}"
        )

    print(
        f"[Lockdownd] Reconstructed Hacktivated lockdownd verified "
        f"(SHA-256: {actual_pat_sha}, {actual_sz} bytes, native ver=0x20100)."
    )


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        sys.exit(130)
