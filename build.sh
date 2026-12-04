#!/usr/bin/env bash
#
# n88ap-8A230m-patcher - Interactive Custom IPSW Builder for iPhone 3GS (iPhone2,1)
# License: GNU General Public License v3.0 (GPL-3.0)
#

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="${SCRIPT_DIR}/bin/macos"
LIB_DIR="${SCRIPT_DIR}/lib"
PROFILES_DIR="${SCRIPT_DIR}/profiles"
TMP_WORK="${SCRIPT_DIR}/tmp_work"
OUT_DIR="${SCRIPT_DIR}/out"

XPWNTOOL="${BIN_DIR}/xpwntool"
DMG_TOOL="${BIN_DIR}/dmg"
HFSPLUS="${BIN_DIR}/hfsplus"

# -----------------------------------------------------------------------------
# Cleanup helpers (auto-clean on startup and EXIT/INT/TERM)
# -----------------------------------------------------------------------------
detach_lingering_mounts() {
    if ! command -v hdiutil >/dev/null 2>&1; then
        return 0
    fi
    local devs
    devs="$(python3 - "${TMP_WORK}" <<'PY'
import plistlib, subprocess, sys
tmp_work = sys.argv[1]
res = subprocess.run(["hdiutil", "info", "-plist"], capture_output=True)
if res.returncode != 0 or not res.stdout:
    sys.exit(0)
try:
    info = plistlib.loads(res.stdout)
except Exception:
    sys.exit(0)
seen = set()
for img in info.get("images", []):
    img_path = img.get("image-path", "")
    matched = tmp_work in img_path
    entities = img.get("system-entities", [])
    for ent in entities:
        mp = ent.get("mount-point", "")
        if mp and tmp_work in mp:
            matched = True
    if matched:
        for ent in entities:
            dev = ent.get("dev-entry", "")
            if dev and dev not in seen:
                seen.add(dev)
                print(dev)
                break
PY
)"
    if [[ -n "${devs}" ]]; then
        echo "[Cleanup] Detaching lingering DMG mount(s) under tmp_work..."
        while IFS= read -r dev; do
            [[ -n "${dev}" ]] && hdiutil detach -force "${dev}" >/dev/null 2>&1 || true
        done <<< "${devs}"
    fi
}

cleanup_workspace() {
    detach_lingering_mounts
    if [[ -d "${TMP_WORK}" ]]; then
        rm -rf "${TMP_WORK}"
    fi
}

on_exit() {
    local status=$?
    cleanup_workspace
    if [[ ${status} -ne 0 ]]; then
        echo ""
        echo "[Aborted] Build exited with status ${status}. Temporary workspace cleaned."
    fi
}

trap on_exit EXIT INT TERM

# -----------------------------------------------------------------------------
# Environment and toolchain checks
# -----------------------------------------------------------------------------
check_environment() {
    if [[ "$(uname -s)" != "Darwin" ]]; then
        echo "[ERROR] This tool currently supports macOS only."
        exit 1
    fi

    echo "[Init] Cleaning any leftover temporary workspace..."
    cleanup_workspace
    mkdir -p "${TMP_WORK}" "${OUT_DIR}"

    echo "[Init] Verifying bundled macOS toolchain and system dependencies..."
    local missing=0
    for tool in "${XPWNTOOL}" "${DMG_TOOL}" "${HFSPLUS}"; do
        if [[ ! -x "${tool}" ]]; then
            echo "  [ERROR] Missing or non-executable bundled tool: ${tool}"
            missing=1
        fi
    done

    for sysbin in python3 /usr/bin/bspatch unzip zip shasum; do
        if ! command -v "${sysbin}" >/dev/null 2>&1 && [[ ! -x "${sysbin}" ]]; then
            echo "  [ERROR] Missing required system tool: ${sysbin}"
            missing=1
        fi
    done

    if [[ ${missing} -ne 0 ]]; then
        echo "[ERROR] Environment check failed. Please restore missing tools and retry."
        exit 1
    fi
    echo "[Init] Toolchain check passed."
}

# -----------------------------------------------------------------------------
# Path sanitization for terminal drag-and-drop fallback
# -----------------------------------------------------------------------------
sanitize_path() {
    python3 - "$1" <<'PY'
import os, sys
raw = sys.argv[1].strip()
# Strip matching outer single or double quotes
if len(raw) >= 2 and ((raw[0] == "'" and raw[-1] == "'") or (raw[0] == '"' and raw[-1] == '"')):
    raw = raw[1:-1]
else:
    # Unescape macOS Terminal drag-and-drop backslash escapes (spaces, parens, commas, quotes, etc.)
    out = []
    i = 0
    while i < len(raw):
        if raw[i] == "\\" and i + 1 < len(raw):
            out.append(raw[i + 1])
            i += 2
        else:
            out.append(raw[i])
            i += 1
    raw = "".join(out)
raw = os.path.expanduser(raw.strip())
print(raw)
PY
}

# -----------------------------------------------------------------------------
# IPSW file selection (Finder dialog + seamless terminal fallback) & validation
# -----------------------------------------------------------------------------
verify_ipsw_file() {
    local profile_path="$1"
    local ipsw_key="$2"
    local file_path="$3"

    python3 - "${profile_path}" "${ipsw_key}" "${file_path}" <<'PY'
import hashlib, json, os, sys, zipfile

profile_path, ipsw_key, file_path = sys.argv[1:4]
with open(profile_path, "r", encoding="utf-8") as f:
    profile = json.load(f)

spec = profile["source_ipsws"][ipsw_key]
expected_sha1 = spec["sha1"].lower()
expected_sha256 = spec["sha256"].lower()
req_files = spec.get("required_files", [])

if not os.path.isfile(file_path):
    print(f"[ERROR] File does not exist: {file_path}")
    sys.exit(1)

if not zipfile.is_zipfile(file_path):
    print(f"[ERROR] File is not a valid ZIP/IPSW archive: {file_path}")
    sys.exit(1)

missing_entries = []
with zipfile.ZipFile(file_path, "r") as zf:
    names = set(zf.namelist())
    for req in req_files:
        if req not in names:
            missing_entries.append(req)

if missing_entries:
    print(f"[ERROR] Wrong firmware archive selected for {spec['name']}.")
    print("        Missing expected internal IPSW entries:")
    for item in missing_entries:
        print(f"          - {item}")
    sys.exit(1)

print("  [Verify] Calculating SHA-1 and SHA-256 (please wait)...")
h1 = hashlib.sha1()
h256 = hashlib.sha256()
with open(file_path, "rb") as f:
    while True:
        chunk = f.read(4 * 1024 * 1024)
        if not chunk:
            break
        h1.update(chunk)
        h256.update(chunk)

actual_sha1 = h1.hexdigest().lower()
actual_sha256 = h256.hexdigest().lower()

if actual_sha1 != expected_sha1 or actual_sha256 != expected_sha256:
    print(f"[ERROR] Checksum verification FAILED for {spec['name']}!")
    print(f"  Expected SHA-1  : {expected_sha1}")
    print(f"  Actual   SHA-1  : {actual_sha1}")
    print(f"  Expected SHA-256: {expected_sha256}")
    print(f"  Actual   SHA-256: {actual_sha256}")
    print("  Refusing to continue with an unverified or wrong IPSW.")
    sys.exit(1)

print(f"  [OK] Verified {os.path.basename(file_path)}")
print(f"       SHA-1  : {actual_sha1}")
print(f"       SHA-256: {actual_sha256}")
PY
}

select_ipsw_file() {
    local profile_path="$1"
    local ipsw_key="$2"
    local prompt_title="$3"
    local expected_name="$4"
    local out_var="$5"

    local chosen=""
    while true; do
        chosen=""
        echo ""
        echo "----------------------------------------------------------------"
        echo "${prompt_title}"
        echo "Expected file: ${expected_name}"
        echo "Note: This tool does NOT download Apple firmware automatically."
        echo "----------------------------------------------------------------"

        if [[ -t 0 ]] && command -v osascript >/dev/null 2>&1; then
            echo "Opening macOS Finder file chooser..."
            local finder_out=""
            if finder_out="$(osascript -e "POSIX path of (choose file with prompt \"${prompt_title}\" of type {\"ipsw\", \"public.zip-archive\"})" 2>/dev/null)"; then
                chosen="$(sanitize_path "${finder_out}")"
                echo "Selected via Finder: ${chosen}"
            else
                echo "Finder selection canceled or unavailable. Falling back to manual path input."
            fi
        else
            echo "Non-interactive stdin detected. Using manual path input mode."
        fi

        if [[ -z "${chosen}" ]]; then
            printf "Drag and drop %s into this terminal and press Enter: " "${expected_name}"
            local manual_in=""
            if ! IFS= read -r manual_in; then
                echo ""
                echo "[ERROR] End of input reached while waiting for ${expected_name}."
                exit 1
            fi
            chosen="$(sanitize_path "${manual_in}")"
        fi

        if [[ -z "${chosen}" ]]; then
            echo "[ERROR] Empty path entered. Please try again."
            [[ ! -t 0 ]] && exit 1
            continue
        fi

        if verify_ipsw_file "${profile_path}" "${ipsw_key}" "${chosen}"; then
            printf -v "${out_var}" '%s' "${chosen}"
            return 0
        else
            if [[ ! -t 0 ]]; then
                exit 1
            fi
            echo "Please select the correct official IPSW file and try again."
        fi
    done
}

# -----------------------------------------------------------------------------
# Interactive menu helpers
# -----------------------------------------------------------------------------
select_profile() {
    local profiles=()
    local f
    for f in "${PROFILES_DIR}"/*.json; do
        [[ -f "${f}" ]] && profiles+=("${f}")
    done

    if [[ ${#profiles[@]} -eq 0 ]]; then
        echo "[ERROR] No firmware profiles found in ${PROFILES_DIR}"
        exit 1
    fi

    echo ""
    echo "================================================================"
    echo "  Step 1: Select Target Firmware Profile"
    echo "================================================================"
    local i=1
    for f in "${profiles[@]}"; do
        local name
        name="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["display_name"])' "${f}")"
        echo "  ${i}) ${name}"
        i=$((i + 1))
    done

    local choice=""
    while true; do
        printf "Enter choice [1-%d] (default 1): " "${#profiles[@]}"
        if ! IFS= read -r choice; then
            echo ""
            echo "[ERROR] Unexpected EOF."
            exit 1
        fi
        choice="${choice:-1}"
        if [[ "${choice}" =~ ^[0-9]+$ ]] && (( choice >= 1 && choice <= ${#profiles[@]} )); then
            SELECTED_PROFILE="${profiles[$((choice - 1))]}"
            break
        fi
        echo "Invalid selection. Please enter a number between 1 and ${#profiles[@]}."
        [[ ! -t 0 ]] && exit 1
    done
}

select_bootrom() {
    echo ""
    echo "================================================================"
    echo "  Step 2: Select iPhone 3GS BootROM Type"
    echo "================================================================"
    echo "  1) Old Bootrom (359.3)"
    echo "     Static 24Kpwn (-xn8824k) in LLB - untethered boot after restore."
    echo "  2) New Bootrom (359.3.2) [Experimental]"
    echo "     Standard LLB signature patches only - requires alloc8 NOR or"
    echo "     Legacy iOS Kit Tethered Just Boot after restore."

    local choice=""
    while true; do
        printf "Enter choice [1-2] (default 1): "
        if ! IFS= read -r choice; then
            echo ""
            echo "[ERROR] Unexpected EOF."
            exit 1
        fi
        choice="${choice:-1}"
        case "${choice}" in
            1)
                BOOTROM_MODE="old"
                BOOTROM_TAG="OldBR"
                break
                ;;
            2)
                BOOTROM_MODE="new"
                BOOTROM_TAG="NewBR"
                break
                ;;
            *)
                echo "Invalid selection. Please enter 1 or 2."
                [[ ! -t 0 ]] && exit 1
                ;;
        esac
    done
}

select_variant() {
    echo ""
    echo "================================================================"
    echo "  Step 3: Select Custom Firmware Variant"
    echo "================================================================"
    echo "  1) Base          - Hacktivation + Beta expiration removal + Baseband preserved"
    echo "  2) AFC2          - Base + AFC2 full root filesystem access"
    echo "  3) AFC2 + Cydia  - Base + AFC2 + bundled open-source Cydia bootstrap"

    local choice=""
    while true; do
        printf "Enter choice [1-3] (default 3): "
        if ! IFS= read -r choice; then
            echo ""
            echo "[ERROR] Unexpected EOF."
            exit 1
        fi
        choice="${choice:-3}"
        case "${choice}" in
            1)
                VARIANT="base"
                VARIANT_SUFFIX=""
                break
                ;;
            2)
                VARIANT="afc2"
                VARIANT_SUFFIX="_AFC2"
                break
                ;;
            3)
                VARIANT="afc2_cydia"
                VARIANT_SUFFIX="_AFC2_Cydia"
                break
                ;;
            *)
                echo "Invalid selection. Please enter 1, 2, or 3."
                [[ ! -t 0 ]] && exit 1
                ;;
        esac
    done
}

select_verbose_ibss() {
    echo ""
    echo "================================================================"
    echo "  Step 4: Restore Ramdisk Verbose Log (-v)"
    echo "================================================================"
    echo "Enable verbose kernel/restore output (-v) in iBSS during restore?"
    echo "(Normal boot iBoot is always left untouched without -v.)"

    local choice=""
    while true; do
        printf "Enable iBSS -v? [y/N]: "
        if ! IFS= read -r choice; then
            echo ""
            echo "[ERROR] Unexpected EOF."
            exit 1
        fi
        choice="${choice:-n}"
        case "${choice}" in
            y|Y|yes|YES)
                VERBOSE_IBSS="yes"
                break
                ;;
            n|N|no|NO)
                VERBOSE_IBSS="no"
                break
                ;;
            *)
                echo "Please enter y or n."
                [[ ! -t 0 ]] && exit 1
                ;;
        esac
    done
}

# -----------------------------------------------------------------------------
# Main execution flow
# -----------------------------------------------------------------------------
main() {
    echo "================================================================"
    echo "  n88ap-8A230m-patcher"
    echo "  iPhone 3GS (iPhone2,1) iOS 4.0 beta 1 (8A230m) Custom IPSW Builder"
    echo "  License: GNU GPL-3.0"
    echo "================================================================"

    check_environment

    SELECTED_PROFILE=""
    BOOTROM_MODE=""
    BOOTROM_TAG=""
    VARIANT=""
    VARIANT_SUFFIX=""
    VERBOSE_IBSS="no"

    select_profile
    select_bootrom
    select_variant
    select_verbose_ibss

    local target_name donor_name product_type ver_tag build_id rootfs_dmg_name
    target_name="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["source_ipsws"]["target"]["name"])' "${SELECTED_PROFILE}")"
    donor_name="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["source_ipsws"]["donor_lockdownd"]["name"])' "${SELECTED_PROFILE}")"
    product_type="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["device"]["product_type"])' "${SELECTED_PROFILE}")"
    ver_tag="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["device"]["version_tag"])' "${SELECTED_PROFILE}")"
    build_id="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["device"]["build"])' "${SELECTED_PROFILE}")"
    rootfs_dmg_name="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["keys"]["RootFS"]["path"])' "${SELECTED_PROFILE}")"

    local TARGET_IPSW=""
    local DONOR_IPSW=""
    select_ipsw_file "${SELECTED_PROFILE}" "target" \
        "Step 5a: Select Stock iOS 4.0 beta 1 (8A230m) IPSW" "${target_name}" TARGET_IPSW
    select_ipsw_file "${SELECTED_PROFILE}" "donor_lockdownd" \
        "Step 5b: Select Official iOS 4.0 GM (8A293) IPSW" "${donor_name}" DONOR_IPSW

    local OUTPUT_NAME="Custom_${product_type}_${ver_tag}_${build_id}_${BOOTROM_TAG}${VARIANT_SUFFIX}.ipsw"
    local OUTPUT_PATH="${OUT_DIR}/${OUTPUT_NAME}"

    echo ""
    echo "================================================================"
    echo "  Build Configuration Summary"
    echo "================================================================"
    echo "  Profile      : $(basename "${SELECTED_PROFILE}")"
    echo "  BootROM      : ${BOOTROM_TAG} (${BOOTROM_MODE})"
    echo "  Variant      : ${VARIANT}"
    echo "  iBSS -v      : ${VERBOSE_IBSS}"
    echo "  Target IPSW  : ${TARGET_IPSW}"
    echo "  Donor IPSW   : ${DONOR_IPSW}"
    echo "  Output IPSW  : ${OUTPUT_PATH}"
    echo "================================================================"
    echo ""

    local ORIG_DIR="${TMP_WORK}/ipsw_orig"
    local STAGE_DIR="${TMP_WORK}/ipsw_stage"
    local LOCKDOWND_OUT="${TMP_WORK}/lockdownd.hacktivated"
    mkdir -p "${ORIG_DIR}" "${STAGE_DIR}"

    echo "[Stage 1/7] Extracting stock 8A230m IPSW..."
    unzip -q "${TARGET_IPSW}" -d "${ORIG_DIR}"

    # Copy base IPSW layout into staging dir (skip stock RootFS DMG since patch_rootfs writes it)
    python3 - "${ORIG_DIR}" "${STAGE_DIR}" "${rootfs_dmg_name}" <<'PY'
import os, shutil, sys
src_root, dst_root, skip_name = sys.argv[1:4]
for entry in os.listdir(src_root):
    if entry == skip_name:
        continue
    s = os.path.join(src_root, entry)
    d = os.path.join(dst_root, entry)
    if os.path.isdir(s):
        shutil.copytree(s, d)
    else:
        shutil.copy2(s, d)
PY

    echo "[Stage 2/7] Patching bootchain (iBSS, iBEC, iBoot, LLB)..."
    local bc_args=(
        --profile "${SELECTED_PROFILE}"
        --ipsw-dir "${ORIG_DIR}"
        --out-dir "${STAGE_DIR}"
        --work-dir "${TMP_WORK}"
        --xpwntool "${XPWNTOOL}"
        --bootrom "${BOOTROM_MODE}"
    )
    if [[ "${VERBOSE_IBSS}" == "yes" ]]; then
        bc_args+=(--verbose-ibss)
    fi
    python3 "${LIB_DIR}/patch_bootchain.py" "${bc_args[@]}"

    echo "[Stage 3/7] Patching kernelcache (AMFI + XNU + AppleImage3NORAccess)..."
    python3 "${LIB_DIR}/patch_kernel.py" \
        --profile "${SELECTED_PROFILE}" \
        --ipsw-dir "${ORIG_DIR}" \
        --out-dir "${STAGE_DIR}" \
        --work-dir "${TMP_WORK}" \
        --xpwntool "${XPWNTOOL}"

    echo "[Stage 4/7] Patching RestoreRamdisk (asr, options.plist, baseband strip) & BuildManifest..."
    python3 "${LIB_DIR}/patch_ramdisk.py" \
        --profile "${SELECTED_PROFILE}" \
        --ipsw-dir "${ORIG_DIR}" \
        --out-dir "${STAGE_DIR}" \
        --work-dir "${TMP_WORK}" \
        --xpwntool "${XPWNTOOL}" \
        --hfsplus "${HFSPLUS}"

    echo "[Stage 5/7] Reconstructing Hacktivated 8A293 lockdownd via bsdiff..."
    python3 "${LIB_DIR}/patch_lockdownd.py" \
        --profile "${SELECTED_PROFILE}" \
        --donor-ipsw "${DONOR_IPSW}" \
        --project-dir "${SCRIPT_DIR}" \
        --work-dir "${TMP_WORK}" \
        --dmg "${DMG_TOOL}" \
        --hfsplus "${HFSPLUS}" \
        --output "${LOCKDOWND_OUT}"

    echo "[Stage 6/7] Patching RootFS (fstab, Beta removal, lockdownd, variant payload)..."
    python3 "${LIB_DIR}/patch_rootfs.py" \
        --profile "${SELECTED_PROFILE}" \
        --ipsw-dir "${ORIG_DIR}" \
        --out-dir "${STAGE_DIR}" \
        --project-dir "${SCRIPT_DIR}" \
        --work-dir "${TMP_WORK}" \
        --dmg "${DMG_TOOL}" \
        --hfsplus "${HFSPLUS}" \
        --lockdownd "${LOCKDOWND_OUT}" \
        --variant "${VARIANT}"

    echo "[Stage 7/7] Packaging final Custom IPSW (store / zero compression)..."
    rm -f "${OUTPUT_PATH}"
    (
        cd "${STAGE_DIR}"
        zip -q -r -0 "${OUTPUT_PATH}" .
    )

    echo "[Verify] Checking ZIP CRC integrity..."
    unzip -tq "${OUTPUT_PATH}" >/dev/null

    local out_size out_sha256
    out_size="$(stat -f%z "${OUTPUT_PATH}")"
    out_sha256="$(shasum -a 256 "${OUTPUT_PATH}" | awk '{print $1}')"

    echo ""
    echo "================================================================"
    echo "  BUILD COMPLETE"
    echo "================================================================"
    echo "  Output  : ${OUTPUT_PATH}"
    echo "  Size    : ${out_size} bytes"
    echo "  SHA-256 : ${out_sha256}"
    echo "  ZIP CRC : OK"
    echo "================================================================"
    echo ""
    echo "Next Steps (Restore):"
    echo "  1. Place your iPhone 3GS into DFU mode."
    echo "  2. Use Legacy iOS Kit -> Restore/Downgrade -> Other (Custom IPSW)"
    echo "     and select the generated IPSW above."
    echo "     (Or enter pwned DFU manually and run: idevicerestore -e -y -c \"${OUTPUT_PATH}\")"
    if [[ "${BOOTROM_MODE}" == "new" ]]; then
        echo ""
        echo "[IMPORTANT - New Bootrom (359.3.2) Experimental Notice]"
        echo "  Because New Bootrom devices do not support 24Kpwn, this IPSW does"
        echo "  NOT include 24Kpwn in LLB. After the restore completes, the device"
        echo "  will remain in DFU/Recovery until you either:"
        echo "    - Install the alloc8 untether exploit into NOR, OR"
        echo "    - Perform a Tethered Just Boot using Legacy iOS Kit."
    else
        echo ""
        echo "[Old Bootrom (359.3)]"
        echo "  24Kpwn is statically embedded in LLB. The device will boot untethered"
        echo "  directly into iOS 4.0 beta 1 after restore completes."
    fi
}

main
