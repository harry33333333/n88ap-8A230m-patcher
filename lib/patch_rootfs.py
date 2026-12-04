#!/usr/bin/env python3
"""
RootFS patcher for iPhone 3GS (iPhone2,1 / n88ap) iOS 4.0 beta 1 (8A230m).
- Decrypts stock 8A230m RootFS DMG
- Updates /private/etc/fstab (sets / to rw 0 1 and /private/var to rw 0 2, removing nosuid,nodev)
- Removes ReleaseType=Beta from /System/Library/CoreServices/SystemVersion.plist
- Installs reconstructed Hacktivated 8A293 /usr/libexec/lockdownd
- Optionally injects AFC2 into /System/Library/Lockdown/Services.plist
- Optionally installs pure open-source Cydia bootstrap from resources/Cydia.tar.gz
- Provides a reserved appsync_patch extension hook (disabled by default)
- Rebuilds compressed UDIF DMG with dmg build
"""

import argparse
import gzip
import json
import os
import plistlib
import posixpath
import shutil
import subprocess
import sys
import tarfile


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


def replace_hfs_file(hfsplus, dmg_path, local_path, target_path, mode, uid=0, gid=0):
    subprocess.run([hfsplus, dmg_path, "rm", target_path], capture_output=True)
    run_cmd([hfsplus, dmg_path, "add", local_path, target_path], f"add {target_path}")
    run_cmd([hfsplus, dmg_path, "chmod", mode, target_path], f"chmod {mode} {target_path}")
    run_cmd([hfsplus, dmg_path, "chown", f"{uid}:{gid}", target_path], f"chown {uid}:{gid} {target_path}")


def repair_cydia_permissions(hfsplus, dmg_path, cydia_tar):
    """
    Work around xpwn hfsplus untar dereferencing symlinks on chmodFile.
    Explicitly restores /usr/lib, /usr/share/terminfo, and every target
    referenced by a symlink in the Cydia archive to its exact original mode.
    """
    fixed = {}
    with tarfile.open(cydia_tar, "r") as tf:
        members = {m.name.lstrip("./"): m for m in tf.getmembers()}
        for norm_name, m in members.items():
            if not m.issym():
                continue
            link_dir = posixpath.dirname("/" + norm_name)
            target = (
                posixpath.normpath(m.linkname)
                if m.linkname.startswith("/")
                else posixpath.normpath(posixpath.join(link_dir, m.linkname))
            )
            rel_target = target.lstrip("/")
            # Follow chained symlinks inside the archive
            seen = set()
            while rel_target in members and members[rel_target].issym() and rel_target not in seen:
                seen.add(rel_target)
                cur = members[rel_target]
                cdir = posixpath.dirname("/" + rel_target)
                target = (
                    posixpath.normpath(cur.linkname)
                    if cur.linkname.startswith("/")
                    else posixpath.normpath(posixpath.join(cdir, cur.linkname))
                )
                rel_target = target.lstrip("/")

            if rel_target in members and not members[rel_target].issym():
                fixed[target] = f"{members[rel_target].mode & 0o7777:o}"
            elif target in ("/usr/lib", "/usr/share/terminfo"):
                fixed[target] = "755"

    # Always guarantee critical system directories keep executable/search bits
    fixed.setdefault("/usr/lib", "755")
    fixed.setdefault("/usr/share/terminfo", "755")

    for target, mode_str in sorted(fixed.items()):
        run_cmd([hfsplus, dmg_path, "chmod", mode_str, target], f"restore mode {mode_str} on {target}")
    print(f"  [OK] Restored exact permissions on {len(fixed)} symlink-referenced targets (including /usr/lib=0755).")


def verify_hfs_entry(hfsplus, dmg_path, parent_dir, entry_name, expected_mode_suffix, expected_uid="0", expected_gid="0"):
    res = run_cmd([hfsplus, dmg_path, "ls", parent_dir], f"verify {parent_dir}/{entry_name}")
    for line in res.stdout.splitlines():
        parts = line.split()
        if len(parts) >= 7 and parts[-1] == entry_name:
            mode_str, uid_str, gid_str = parts[0], parts[1], parts[2]
            if mode_str.endswith(expected_mode_suffix) and uid_str == expected_uid and gid_str == expected_gid:
                return
            raise ValueError(
                f"RootFS permission check failed for {parent_dir}/{entry_name}: "
                f"got mode={mode_str} {uid_str}:{gid_str}, expected *{expected_mode_suffix} {expected_uid}:{expected_gid}"
            )
    raise ValueError(f"RootFS entry missing: {parent_dir}/{entry_name}")


def apply_appsync_patch_hook(hfsplus, rootfs_dmg, profile, work_dir):
    """Reserved extension hook for future AppSync patching (disabled by default)."""
    hook_cfg = profile.get("appsync_patch", {})
    if not hook_cfg.get("enabled", False):
        print("[RootFS] AppSync patch hook: disabled (reserved for future release).")
        return

    target_bin = hook_cfg.get("target_binary", "/usr/libexec/installd")
    patches = hook_cfg.get("patches", [])
    if not patches:
        print(f"[RootFS] AppSync patch hook enabled for {target_bin}, but no patches are configured; skipping.")
        return

    raise NotImplementedError("Custom AppSync patch execution is not yet enabled for this profile.")


def main():
    parser = argparse.ArgumentParser(description="Patch 8A230m RootFS image")
    parser.add_argument("--profile", required=True, help="Path to firmware profile JSON")
    parser.add_argument("--ipsw-dir", required=True, help="Extracted stock IPSW directory")
    parser.add_argument("--out-dir", required=True, help="Staged custom IPSW directory")
    parser.add_argument("--project-dir", required=True, help="Project root directory")
    parser.add_argument("--work-dir", required=True, help="Temporary working directory")
    parser.add_argument("--dmg", required=True, help="Path to dmg binary")
    parser.add_argument("--hfsplus", required=True, help="Path to hfsplus binary")
    parser.add_argument("--lockdownd", required=True, help="Path to reconstructed hacktivated lockdownd")
    parser.add_argument("--variant", choices=["base", "afc2", "afc2_cydia"], required=True, help="Firmware variant")
    args = parser.parse_args()

    with open(args.profile, "r", encoding="utf-8") as f:
        profile = json.load(f)

    rfs_dir = os.path.join(args.work_dir, "rootfs")
    os.makedirs(rfs_dir, exist_ok=True)

    rfs_key_info = profile["keys"]["RootFS"]
    rfs_cfg = profile["patches"]["rootfs"]

    src_dmg = os.path.join(args.ipsw_dir, rfs_key_info["path"])
    dst_dmg = os.path.join(args.out_dir, rfs_key_info["path"])
    rw_dmg = os.path.join(rfs_dir, "RootFS.rw.dmg")

    # 1. Decrypt stock 8A230m RootFS
    print(f"[RootFS] Decrypting {rfs_key_info['path']}...")
    run_cmd([args.dmg, "extract", src_dmg, rw_dmg, "-k", rfs_key_info["key"]], "decrypt 8A230m RootFS")

    # 2. Patch /private/etc/fstab (rw 0 1 and rw 0 2, removing nosuid,nodev from /private/var)
    fstab_local = os.path.join(rfs_dir, "fstab")
    with open(fstab_local, "w", encoding="utf-8", newline="\n") as f:
        f.write(rfs_cfg["fstab_content"])
    replace_hfs_file(args.hfsplus, rw_dmg, fstab_local, rfs_cfg["fstab_path"], "644", 0, 0)
    print(f"  [OK] Updated {rfs_cfg['fstab_path']} (/ -> rw 0 1, /private/var -> rw 0 2)")

    # 3. Remove ReleaseType=Beta from SystemVersion.plist
    sv_path = rfs_cfg["system_version_plist"]
    sv_orig = os.path.join(rfs_dir, "SystemVersion.orig.plist")
    sv_patched = os.path.join(rfs_dir, "SystemVersion.patched.plist")
    run_cmd([args.hfsplus, rw_dmg, "extract", sv_path, sv_orig], "extract SystemVersion.plist")
    with open(sv_orig, "rb") as f:
        sv_plist = plistlib.load(f)
    removed_val = sv_plist.pop("ReleaseType", None)
    with open(sv_patched, "wb") as f:
        plistlib.dump(sv_plist, f, fmt=plistlib.FMT_XML, sort_keys=True)
    replace_hfs_file(args.hfsplus, rw_dmg, sv_patched, sv_path, "644", 0, 0)
    print(f"  [OK] Updated {sv_path} (removed ReleaseType={removed_val!r})")

    # 4. Install Hacktivated 8A293 /usr/libexec/lockdownd
    ld_target = profile["source_ipsws"]["donor_lockdownd"]["lockdownd"]["rootfs_path"]
    replace_hfs_file(args.hfsplus, rw_dmg, args.lockdownd, ld_target, "755", 0, 0)
    print(f"  [OK] Installed Hacktivated {ld_target} (0755 root:wheel)")

    # 5. Optional AFC2 service injection
    if args.variant in ("afc2", "afc2_cydia"):
        svc_path = rfs_cfg["services_plist"]
        svc_orig = os.path.join(rfs_dir, "Services.orig.plist")
        svc_patched = os.path.join(rfs_dir, "Services.patched.plist")
        run_cmd([args.hfsplus, rw_dmg, "extract", svc_path, svc_orig], "extract Services.plist")
        with open(svc_orig, "rb") as f:
            svc_plist = plistlib.load(f)
        svc_plist[rfs_cfg["afc2_service_key"]] = rfs_cfg["afc2_service_value"]
        with open(svc_patched, "wb") as f:
            plistlib.dump(svc_plist, f, fmt=plistlib.FMT_BINARY, sort_keys=True)
        replace_hfs_file(args.hfsplus, rw_dmg, svc_patched, svc_path, "644", 0, 0)
        print(f"  [OK] Added {rfs_cfg['afc2_service_key']} to {svc_path}")

    # 6. Optional Cydia open-source bootstrap installation
    if args.variant == "afc2_cydia":
        cydia_gz = os.path.join(args.project_dir, rfs_cfg["cydia_archive"])
        if not os.path.isfile(cydia_gz):
            raise FileNotFoundError(f"Missing Cydia archive: {cydia_gz}")
        cydia_tar = os.path.join(rfs_dir, "Cydia.tar")
        print(f"[RootFS] Decompressing {rfs_cfg['cydia_archive']}...")
        with gzip.open(cydia_gz, "rb") as src, open(cydia_tar, "wb") as dst:
            shutil.copyfileobj(src, dst, length=1024 * 1024)
        print("[RootFS] Installing Cydia bootstrap into RootFS...")
        run_cmd([args.hfsplus, rw_dmg, "untar", cydia_tar], "untar Cydia bootstrap")
        repair_cydia_permissions(args.hfsplus, rw_dmg, cydia_tar)
        os.remove(cydia_tar)

        # Verify critical system directory and Cydia binary permissions inside RootFS
        verify_hfs_entry(args.hfsplus, rw_dmg, "/usr", "lib", "40755", "0", "0")
        verify_hfs_entry(args.hfsplus, rw_dmg, "/bin", "bash", "00755", "0", "0")
        verify_hfs_entry(args.hfsplus, rw_dmg, "/sbin", "reboot", "00755", "0", "0")
        verify_hfs_entry(args.hfsplus, rw_dmg, "/Applications/Cydia.app", "Cydia_", "06755", "0", "0")
        print("  [OK] Cydia installed and verified (/usr/lib=0755, /bin/bash=0755, Cydia_=6755 root:wheel).")

    # 7. Reserved AppSync extension hook
    apply_appsync_patch_hook(args.hfsplus, rw_dmg, profile, rfs_dir)

    # 8. Final critical permission sanity checks for all variants
    verify_hfs_entry(args.hfsplus, rw_dmg, "/usr", "lib", "40755", "0", "0")
    verify_hfs_entry(args.hfsplus, rw_dmg, "/usr/libexec", "lockdownd", "00755", "0", "0")
    verify_hfs_entry(args.hfsplus, rw_dmg, "/private/etc", "fstab", "00644", "0", "0")
    verify_hfs_entry(args.hfsplus, rw_dmg, "/System/Library/CoreServices", "SystemVersion.plist", "00644", "0", "0")

    # 9. Rebuild compressed UDIF DMG for ASR restore
    print(f"[RootFS] Rebuilding compressed RootFS DMG ({rfs_key_info['path']})...")
    if os.path.exists(dst_dmg):
        os.remove(dst_dmg)
    run_cmd([args.dmg, "build", rw_dmg, dst_dmg], "build compressed RootFS DMG")
    os.remove(rw_dmg)
    print(f"[RootFS] Built {rfs_key_info['path']} ({os.path.getsize(dst_dmg)} bytes).")


if __name__ == "__main__":
    main()
