#!/usr/bin/env python3
"""
RestoreRamdisk and BuildManifest patcher for iPhone 3GS (8A230m).
- Strips baseband firmware files from RestoreRamdisk
- Replaces /usr/sbin/asr with in-place patched binary (via patch_asr)
- Updates /usr/local/share/restore/options.plist (UpdateBaseband=false, SystemPartitionSize=800)
- Repacks RestoreRamdisk IMG3 and verifies round-trip integrity
- Updates BuildManifest.plist (removes BasebandFirmware variant key, adds SupportedProductTypes)
"""

import argparse
import json
import os
import plistlib
import subprocess
import sys

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
if SCRIPT_DIR not in sys.path:
    sys.path.insert(0, SCRIPT_DIR)

from patch_asr import patch_asr_file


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


def patch_build_manifest(src_manifest, dst_manifest, bm_cfg):
    with open(src_manifest, "rb") as f:
        manifest = plistlib.load(f)

    strip_keys = set(bm_cfg.get("strip_variant_keys", []))
    for identity in manifest.get("BuildIdentities", []):
        vc = identity.get("Info", {}).get("VariantContents", {})
        for k in list(vc.keys()):
            if k in strip_keys:
                del vc[k]

    manifest["SupportedProductTypes"] = list(bm_cfg["supported_product_types"])

    with open(dst_manifest, "wb") as f:
        plistlib.dump(manifest, f, fmt=plistlib.FMT_XML, sort_keys=True)

    print(
        f"[Manifest] Updated BuildManifest.plist "
        f"(SupportedProductTypes={manifest['SupportedProductTypes']}, stripped {sorted(strip_keys)})."
    )


def main():
    parser = argparse.ArgumentParser(description="Patch RestoreRamdisk and BuildManifest.plist")
    parser.add_argument("--profile", required=True, help="Path to firmware profile JSON")
    parser.add_argument("--ipsw-dir", required=True, help="Extracted stock IPSW directory")
    parser.add_argument("--out-dir", required=True, help="Staged custom IPSW directory")
    parser.add_argument("--work-dir", required=True, help="Temporary working directory")
    parser.add_argument("--xpwntool", required=True, help="Path to xpwntool binary")
    parser.add_argument("--hfsplus", required=True, help="Path to hfsplus binary")
    args = parser.parse_args()

    with open(args.profile, "r", encoding="utf-8") as f:
        profile = json.load(f)

    rd_dir = os.path.join(args.work_dir, "ramdisk")
    os.makedirs(rd_dir, exist_ok=True)

    rd_key_info = profile["keys"]["RestoreRamdisk"]
    rd_cfg = profile["patches"]["ramdisk"]
    asr_cfg = profile["patches"]["asr"]

    rel_path = rd_key_info["path"]
    iv = rd_key_info["iv"]
    key = rd_key_info["key"]

    src_img3 = os.path.join(args.ipsw_dir, rel_path)
    dst_img3 = os.path.join(args.out_dir, rel_path)
    raw_dmg = os.path.join(rd_dir, "RestoreRamdisk.raw.dmg")
    ver_dmg = os.path.join(rd_dir, "RestoreRamdisk.verify.dmg")
    asr_orig = os.path.join(rd_dir, "asr.orig")
    asr_patched = os.path.join(rd_dir, "asr.patched")
    options_local = os.path.join(rd_dir, "options.plist")

    # 1. Decrypt RestoreRamdisk IMG3 -> raw HFS+ DMG
    print("[Ramdisk] Decrypting RestoreRamdisk...")
    run_cmd([args.xpwntool, src_img3, raw_dmg, "-k", key, "-iv", iv], "decrypt RestoreRamdisk")

    # 2. Strip baseband firmware images to free space and skip baseband flashing
    for target in rd_cfg["remove_files"]:
        print(f"  [RM] {target}")
        run_cmd([args.hfsplus, raw_dmg, "rm", target], f"remove {target} from ramdisk")

    # 3. Extract, patch in-place, and replace /usr/sbin/asr
    asr_rd_path = asr_cfg["ramdisk_path"]
    run_cmd([args.hfsplus, raw_dmg, "extract", asr_rd_path, asr_orig], "extract asr from ramdisk")
    patch_asr_file(asr_orig, asr_patched, asr_cfg)

    run_cmd([args.hfsplus, raw_dmg, "rm", asr_rd_path], "remove stock asr")
    run_cmd([args.hfsplus, raw_dmg, "add", asr_patched, asr_rd_path], "add patched asr")
    run_cmd([args.hfsplus, raw_dmg, "chmod", "755", asr_rd_path], "chmod asr 755")
    run_cmd([args.hfsplus, raw_dmg, "chown", "0:0", asr_rd_path], "chown asr 0:0")

    # 4. Write updated options.plist
    opts_rd_path = rd_cfg["options_plist_path"]
    with open(options_local, "wb") as f:
        plistlib.dump(rd_cfg["options_plist"], f, fmt=plistlib.FMT_XML, sort_keys=True)

    subprocess.run([args.hfsplus, raw_dmg, "rm", opts_rd_path], capture_output=True)
    run_cmd([args.hfsplus, raw_dmg, "add", options_local, opts_rd_path], "add options.plist")
    run_cmd([args.hfsplus, raw_dmg, "chmod", "644", opts_rd_path], "chmod options.plist 644")
    run_cmd([args.hfsplus, raw_dmg, "chown", "0:0", opts_rd_path], "chown options.plist 0:0")
    print(f"  [OK] Updated {opts_rd_path} (SystemPartitionSize={rd_cfg['options_plist']['SystemPartitionSize']}, UpdateBaseband=false)")

    # 5. Repack RestoreRamdisk IMG3
    print("[Ramdisk] Repacking RestoreRamdisk IMG3...")
    run_cmd(
        [args.xpwntool, raw_dmg, dst_img3, "-t", src_img3, "-k", key, "-iv", iv],
        "pack RestoreRamdisk",
    )

    # Round-trip verify
    run_cmd([args.xpwntool, dst_img3, ver_dmg, "-k", key, "-iv", iv], "verify RestoreRamdisk")
    if open(ver_dmg, "rb").read() != open(raw_dmg, "rb").read():
        raise ValueError("RestoreRamdisk: round-trip verification mismatch!")
    os.remove(ver_dmg)
    print(f"[Ramdisk] Repacked and round-trip verified ({os.path.getsize(dst_img3)} bytes).")

    # 6. Patch BuildManifest.plist
    patch_build_manifest(
        os.path.join(args.ipsw_dir, "BuildManifest.plist"),
        os.path.join(args.out_dir, "BuildManifest.plist"),
        profile["patches"]["build_manifest"],
    )


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        sys.exit(130)
