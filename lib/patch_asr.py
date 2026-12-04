#!/usr/bin/env python3
"""
In-place ASR patcher for iOS 4.0 beta 1 (8A230m).
Applies the 10-byte image signature verification bypass jump and recomputes
the 20-byte SHA-1 hash for page 0x12 directly inside the existing iOS 4.0
CodeDirectory (ver=0x20100). Never re-signs with modern ldid, which would
break iOS 4.0 __LINKEDIT alignment and CodeDirectory version compatibility.
"""

import argparse
import hashlib
import json
import struct
import sys

MH_MAGIC = 0xFEEDFACE
LC_CODE_SIGNATURE = 0x1D
CSMAGIC_EMBEDDED_SIGNATURE = 0xFADE0CC0
CSMAGIC_CODEDIRECTORY = 0xFADE0C02


def parse_hex_int(val):
    return int(val, 16) if isinstance(val, str) else int(val)


def find_codedirectory_page_hash_offset(data, page_index):
    """Locate the CodeDirectory page hash offset via Mach-O LC_CODE_SIGNATURE."""
    magic, _, _, _, ncmds, _, _ = struct.unpack_from("<7I", data, 0)
    if magic != MH_MAGIC:
        raise ValueError(f"asr: unexpected Mach-O magic 0x{magic:08x}")

    pos = 28
    cs_off = None
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<2I", data, pos)
        if cmd == LC_CODE_SIGNATURE:
            cs_off, _ = struct.unpack_from("<2I", data, pos + 8)
            break
        pos += cmdsize

    if cs_off is None:
        raise ValueError("asr: LC_CODE_SIGNATURE not found")

    sb_magic, _, sb_count = struct.unpack_from(">3I", data, cs_off)
    if sb_magic != CSMAGIC_EMBEDDED_SIGNATURE:
        raise ValueError(f"asr: unexpected SuperBlob magic 0x{sb_magic:08x}")

    cd_off = None
    for idx in range(sb_count):
        slot_type, rel_off = struct.unpack_from(">2I", data, cs_off + 12 + idx * 8)
        if slot_type == 0:
            cd_off = cs_off + rel_off
            break

    if cd_off is None:
        raise ValueError("asr: CodeDirectory slot not found")

    cd_magic, _, cd_version, _, hash_offset, _, n_special, n_code, _, hash_size, hash_type, _, page_shift = (
        struct.unpack_from(">9I4B", data, cd_off)
    )
    if cd_magic != CSMAGIC_CODEDIRECTORY:
        raise ValueError(f"asr: unexpected CodeDirectory magic 0x{cd_magic:08x}")
    if cd_version != 0x20100:
        raise ValueError(f"asr: unexpected CodeDirectory version 0x{cd_version:x} (expected 0x20100)")
    if hash_size != 20 or hash_type != 1:
        raise ValueError(f"asr: unexpected hash format (size={hash_size}, type={hash_type})")
    if page_index >= n_code:
        raise ValueError(f"asr: page index {page_index} out of range (nCodeSlots={n_code})")

    page_size = 1 << page_shift
    slot_file_offset = cd_off + hash_offset + page_index * hash_size
    return slot_file_offset, page_size, cd_version


def patch_asr_file(input_path, output_path, asr_cfg):
    data = open(input_path, "rb").read()
    expected_sz = asr_cfg["expected_size"]
    if len(data) != expected_sz:
        raise ValueError(f"asr: expected size {expected_sz}, got {len(data)}")

    patch_off = parse_hex_int(asr_cfg["patch_offset"])
    orig_bytes = bytes.fromhex(asr_cfg["orig_bytes"])
    patch_bytes = bytes.fromhex(asr_cfg["patch_bytes"])
    page_index = int(asr_cfg["page_index"])
    expected_cd_off = parse_hex_int(asr_cfg["cd_hash_offset"])

    cd_hash_off, page_size, cd_version = find_codedirectory_page_hash_offset(data, page_index)
    if cd_hash_off != expected_cd_off:
        raise ValueError(
            f"asr: CodeDirectory hash offset mismatch: parsed 0x{cd_hash_off:06x}, "
            f"profile 0x{expected_cd_off:06x}"
        )
    if page_size != int(asr_cfg["page_size"]):
        raise ValueError(f"asr: page size mismatch ({page_size})")

    actual_code = data[patch_off : patch_off + len(orig_bytes)]
    if actual_code != orig_bytes:
        raise ValueError(
            f"asr: unexpected bytes at 0x{patch_off:06x}: "
            f"expected {orig_bytes.hex()}, got {actual_code.hex()}"
        )

    page_start = page_index * page_size
    page_end = page_start + page_size
    if not (page_start <= patch_off and patch_off + len(patch_bytes) <= page_end):
        raise ValueError("asr: patch bytes cross page boundary")

    orig_page_sha1 = hashlib.sha1(data[page_start:page_end]).digest()
    stored_sha1 = data[cd_hash_off : cd_hash_off + 20]
    if orig_page_sha1 != stored_sha1:
        raise ValueError("asr: original page SHA-1 does not match stored CodeDirectory hash")
    if orig_page_sha1.hex() != asr_cfg["expected_orig_page_sha1"]:
        raise ValueError(
            f"asr: original page SHA-1 mismatch: got {orig_page_sha1.hex()}, "
            f"expected {asr_cfg['expected_orig_page_sha1']}"
        )

    buf = bytearray(data)
    buf[patch_off : patch_off + len(patch_bytes)] = patch_bytes

    new_page_sha1 = hashlib.sha1(bytes(buf[page_start:page_end])).digest()
    if new_page_sha1.hex() != asr_cfg["expected_patched_page_sha1"]:
        raise ValueError(
            f"asr: recomputed page SHA-1 mismatch: got {new_page_sha1.hex()}, "
            f"expected {asr_cfg['expected_patched_page_sha1']}"
        )
    buf[cd_hash_off : cd_hash_off + 20] = new_page_sha1

    with open(output_path, "wb") as f:
        f.write(buf)

    print(
        f"[ASR] Patched in-place at 0x{patch_off:06x} and updated page 0x{page_index:x} "
        f"SHA-1 at 0x{cd_hash_off:06x} (CodeDirectory ver=0x{cd_version:x} preserved)."
    )


def main():
    parser = argparse.ArgumentParser(description="Patch /usr/sbin/asr in-place with page SHA-1 update")
    parser.add_argument("--profile", required=True, help="Path to firmware profile JSON")
    parser.add_argument("--input", required=True, help="Path to stock asr binary")
    parser.add_argument("--output", required=True, help="Path to patched asr binary")
    args = parser.parse_args()

    with open(args.profile, "r", encoding="utf-8") as f:
        profile = json.load(f)

    patch_asr_file(args.input, args.output, profile["patches"]["asr"])


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        sys.exit(130)
