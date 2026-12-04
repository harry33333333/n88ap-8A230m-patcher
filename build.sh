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
# Terminal color & style definitions (auto-disabled if non-TTY or NO_COLOR set)
# -----------------------------------------------------------------------------
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    C_RESET=$'\033[0m'
    C_BOLD=$'\033[1m'
    C_DIM=$'\033[2m'
    C_RED=$'\033[1;31m'
    C_GREEN=$'\033[1;32m'
    C_YELLOW=$'\033[1;33m'
    C_BLUE=$'\033[1;34m'
    C_MAGENTA=$'\033[1;35m'
    C_CYAN=$'\033[1;36m'
    C_WHITE=$'\033[1;37m'
else
    C_RESET=""
    C_BOLD=""
    C_DIM=""
    C_RED=""
    C_GREEN=""
    C_YELLOW=""
    C_BLUE=""
    C_MAGENTA=""
    C_CYAN=""
    C_WHITE=""
fi

print_banner() {
    printf "%s================================================================%s\n" "${C_CYAN}" "${C_RESET}"
    printf "  %s%sn88ap-8A230m-patcher%s %s(v1.0.2)%s\n" "${C_BOLD}" "${C_CYAN}" "${C_RESET}" "${C_DIM}" "${C_RESET}"
    printf "  %siPhone 3GS (iPhone2,1) iOS 4.0 beta 1 (8A230m) IPSW Builder%s\n" "${C_WHITE}" "${C_RESET}"
    printf "  %sLicense: GNU GPL-3.0  |  Press Ctrl+C anytime to abort%s\n" "${C_DIM}" "${C_RESET}"
    printf "%s================================================================%s\n" "${C_CYAN}" "${C_RESET}"
}

print_section() {
    local title="$1"
    printf "\n%s================================================================%s\n" "${C_BLUE}" "${C_RESET}"
    printf "  %s%s%s\n" "${C_BOLD}${C_WHITE}" "${title}" "${C_RESET}"
    printf "%s================================================================%s\n" "${C_BLUE}" "${C_RESET}"
}

info()  { printf "%s[INFO]%s %s\n" "${C_CYAN}" "${C_RESET}" "$1"; }
ok()    { printf "%s[OK]%s   %s\n" "${C_GREEN}" "${C_RESET}" "$1"; }
warn()  { printf "%s[WARN]%s %s\n" "${C_YELLOW}" "${C_RESET}" "$1"; }
err()   { printf "%s[ERROR]%s %s\n" "${C_RED}" "${C_RESET}" "$1" >&2; }
stage() { printf "\n%s==> %s%s\n" "${C_MAGENTA}" "$1" "${C_RESET}"; }

# -----------------------------------------------------------------------------
# Cleanup & signal handling (supports immediate Ctrl+C interruption)
# -----------------------------------------------------------------------------
CLEANED_UP=0
INTERRUPTED=0

detach_lingering_mounts() {
    if ! command -v hdiutil >/dev/null 2>&1; then
        return 0
    fi
    local devs
    devs="$(python3 - "${TMP_WORK}" 2>/dev/null <<'PY' || true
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
        warn "Detaching lingering DMG mount(s) under tmp_work..."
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

on_interrupt() {
    trap '' INT TERM
    INTERRUPTED=1
    printf "\n\n%s[Interrupted]%s Caught Ctrl+C (SIGINT). Stopping active tasks and cleaning up...\n" "${C_YELLOW}" "${C_RESET}"
    # Terminate any direct child processes (e.g. dmg, xpwntool, python3, osascript)
    pkill -TERM -P $$ >/dev/null 2>&1 || true
    sleep 0.1
    pkill -KILL -P $$ >/dev/null 2>&1 || true
    if [[ ${CLEANED_UP} -eq 0 ]]; then
        CLEANED_UP=1
        cleanup_workspace
    fi
    printf "%s[Cleaned]%s Temporary workspace removed. Exited safely.\n" "${C_DIM}" "${C_RESET}"
    exit 130
}

on_exit() {
    local status=$?
    if [[ ${CLEANED_UP} -eq 0 ]]; then
        CLEANED_UP=1
        cleanup_workspace
    fi
    if [[ ${INTERRUPTED} -eq 0 && ${status} -ne 0 ]]; then
        printf "\n%s[Aborted]%s Build exited with status %d. Temporary workspace cleaned.\n" "${C_RED}" "${C_RESET}" "${status}"
    fi
}

trap on_interrupt INT TERM
trap on_exit EXIT

# -----------------------------------------------------------------------------
# Environment and toolchain checks
# -----------------------------------------------------------------------------
check_environment() {
    if [[ "$(uname -s)" != "Darwin" ]]; then
        err "This tool currently supports macOS only."
        exit 1
    fi

    info "Cleaning any leftover temporary workspace..."
    cleanup_workspace
    mkdir -p "${TMP_WORK}" "${OUT_DIR}"

    info "Verifying bundled macOS toolchain and system dependencies..."
    local missing=0
    for tool in "${XPWNTOOL}" "${DMG_TOOL}" "${HFSPLUS}"; do
        if [[ ! -x "${tool}" ]]; then
            err "Missing or non-executable bundled tool: ${tool}"
            missing=1
        fi
    done

    for sysbin in python3 /usr/bin/bspatch unzip zip shasum; do
        if ! command -v "${sysbin}" >/dev/null 2>&1 && [[ ! -x "${sysbin}" ]]; then
            err "Missing required system tool: ${sysbin}"
            missing=1
        fi
    done

    if [[ ${missing} -ne 0 ]]; then
        err "Environment check failed. Please restore missing tools and retry."
        exit 1
    fi
    ok "Toolchain check passed."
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

try:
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
except KeyboardInterrupt:
    sys.exit(130)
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
        printf "\n%s----------------------------------------------------------------%s\n" "${C_BLUE}" "${C_RESET}"
        printf "%s%s%s\n" "${C_BOLD}${C_WHITE}" "${prompt_title}" "${C_RESET}"
        printf "Expected file: %s%s%s\n" "${C_CYAN}" "${expected_name}" "${C_RESET}"
        printf "%sNote: This tool does NOT download Apple firmware automatically.%s\n" "${C_DIM}" "${C_RESET}"
        printf "%s----------------------------------------------------------------%s\n" "${C_BLUE}" "${C_RESET}"

        if [[ -t 0 ]] && command -v osascript >/dev/null 2>&1; then
            info "Opening macOS Finder file chooser..."
            local finder_out=""
            local osa_rc=0
            set +e
            finder_out="$(osascript -e "POSIX path of (choose file with prompt \"${prompt_title}\" of type {\"ipsw\", \"public.zip-archive\"})" 2>/dev/null)"
            osa_rc=$?
            set -e
            if [[ ${INTERRUPTED} -eq 1 || ${osa_rc} -eq 130 || ${osa_rc} -eq 143 ]]; then
                exit 130
            fi
            if [[ ${osa_rc} -eq 0 && -n "${finder_out}" ]]; then
                chosen="$(sanitize_path "${finder_out}")"
                printf "Selected via Finder: %s%s%s\n" "${C_CYAN}" "${chosen}" "${C_RESET}"
            else
                warn "Finder selection canceled or unavailable. Falling back to manual path input."
            fi
        else
            printf "%sNon-interactive stdin detected. Using manual path input mode.%s\n" "${C_DIM}" "${C_RESET}"
        fi

        if [[ -z "${chosen}" ]]; then
            printf "%sDrag and drop %s into this terminal and press Enter:%s " "${C_BOLD}" "${expected_name}" "${C_RESET}"
            local manual_in=""
            if ! IFS= read -r manual_in; then
                [[ ${INTERRUPTED} -eq 1 ]] && exit 130
                echo ""
                err "End of input reached while waiting for ${expected_name}."
                exit 1
            fi
            chosen="$(sanitize_path "${manual_in}")"
        fi

        if [[ -z "${chosen}" ]]; then
            err "Empty path entered. Please try again."
            [[ ! -t 0 ]] && exit 1
            continue
        fi

        local ver_rc=0
        set +e
        verify_ipsw_file "${profile_path}" "${ipsw_key}" "${chosen}"
        ver_rc=$?
        set -e
        if [[ ${INTERRUPTED} -eq 1 || ${ver_rc} -eq 130 ]]; then
            exit 130
        fi
        if [[ ${ver_rc} -eq 0 ]]; then
            printf -v "${out_var}" '%s' "${chosen}"
            return 0
        else
            if [[ ! -t 0 ]]; then
                exit 1
            fi
            warn "Please select the correct official IPSW file and try again."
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
        err "No firmware profiles found in ${PROFILES_DIR}"
        exit 1
    fi

    print_section "Step 1: Select Target Firmware Profile"
    local i=1
    for f in "${profiles[@]}"; do
        local name
        name="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["display_name"])' "${f}")"
        printf "  %s%d)%s %s%s%s\n" "${C_CYAN}" "${i}" "${C_RESET}" "${C_BOLD}" "${name}" "${C_RESET}"
        i=$((i + 1))
    done

    local choice=""
    while true; do
        printf "\n%sEnter choice [1-%d] (default 1):%s " "${C_BOLD}" "${#profiles[@]}" "${C_RESET}"
        if ! IFS= read -r choice; then
            [[ ${INTERRUPTED} -eq 1 ]] && exit 130
            echo ""
            err "Unexpected EOF."
            exit 1
        fi
        choice="${choice:-1}"
        if [[ "${choice}" =~ ^[0-9]+$ ]] && (( choice >= 1 && choice <= ${#profiles[@]} )); then
            SELECTED_PROFILE="${profiles[$((choice - 1))]}"
            break
        fi
        warn "Invalid selection. Please enter a number between 1 and ${#profiles[@]}."
        [[ ! -t 0 ]] && exit 1
    done
}

select_bootrom() {
    print_section "Step 2: Select iPhone 3GS BootROM Type"
    printf "  %s1)%s %sOld Bootrom (359.3)%s %s[Recommended]%s\n" "${C_CYAN}" "${C_RESET}" "${C_BOLD}" "${C_RESET}" "${C_GREEN}" "${C_RESET}"
    printf "     %sStatic 24Kpwn (-xn8824k) in LLB - untethered boot after restore.%s\n" "${C_DIM}" "${C_RESET}"
    printf "  %s2)%s %sNew Bootrom (359.3.2)%s %s[Experimental]%s\n" "${C_CYAN}" "${C_RESET}" "${C_BOLD}" "${C_RESET}" "${C_YELLOW}" "${C_RESET}"
    printf "     %sStandard LLB signature patches only - requires alloc8 NOR or%s\n" "${C_DIM}" "${C_RESET}"
    printf "     %sLegacy iOS Kit Tethered Just Boot after restore.%s\n" "${C_DIM}" "${C_RESET}"

    local choice=""
    while true; do
        printf "\n%sEnter choice [1-2] (default 1):%s " "${C_BOLD}" "${C_RESET}"
        if ! IFS= read -r choice; then
            [[ ${INTERRUPTED} -eq 1 ]] && exit 130
            echo ""
            err "Unexpected EOF."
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
                warn "Invalid selection. Please enter 1 or 2."
                [[ ! -t 0 ]] && exit 1
                ;;
        esac
    done
}

select_variant() {
    print_section "Step 3: Select Custom Firmware Variant"
    printf "  %s1)%s %sBase%s          %s- Hacktivation + Beta expiration removal + Baseband preserved%s\n" "${C_CYAN}" "${C_RESET}" "${C_BOLD}" "${C_RESET}" "${C_DIM}" "${C_RESET}"
    printf "  %s2)%s %sAFC2%s          %s- Base + AFC2 full root filesystem access%s\n" "${C_CYAN}" "${C_RESET}" "${C_BOLD}" "${C_RESET}" "${C_DIM}" "${C_RESET}"
    printf "  %s3)%s %sAFC2 + Cydia%s  %s- Base + AFC2 + bundled open-source Cydia bootstrap%s\n" "${C_CYAN}" "${C_RESET}" "${C_BOLD}" "${C_RESET}" "${C_DIM}" "${C_RESET}"

    local choice=""
    while true; do
        printf "\n%sEnter choice [1-3] (default 3):%s " "${C_BOLD}" "${C_RESET}"
        if ! IFS= read -r choice; then
            [[ ${INTERRUPTED} -eq 1 ]] && exit 130
            echo ""
            err "Unexpected EOF."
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
                warn "Invalid selection. Please enter 1, 2, or 3."
                [[ ! -t 0 ]] && exit 1
                ;;
        esac
    done
}

ask_yes_no() {
    local prompt_label="$1"
    local out_var="$2"
    local choice=""
    while true; do
        printf "%s%s [y/N]:%s " "${C_BOLD}" "${prompt_label}" "${C_RESET}"
        if ! IFS= read -r choice; then
            [[ ${INTERRUPTED} -eq 1 ]] && exit 130
            echo ""
            err "Unexpected EOF."
            exit 1
        fi
        choice="${choice:-n}"
        case "${choice}" in
            y|Y|yes|YES)
                printf -v "${out_var}" '%s' "yes"
                return 0
                ;;
            n|N|no|NO)
                printf -v "${out_var}" '%s' "no"
                return 0
                ;;
            *)
                warn "Please enter y or n."
                [[ ! -t 0 ]] && exit 1
                ;;
        esac
    done
}

select_verbose_options() {
    print_section "Step 4: Verbose Boot Options (-v)"

    printf "%s4a) Restore Stage Verbose Boot (iBSS -v)%s\n" "${C_BOLD}${C_CYAN}" "${C_RESET}"
    printf "    %sDisplays live kernel/restored/asr text logs on screen during restore.%s\n" "${C_DIM}" "${C_RESET}"
    ask_yes_no "    Enable verbose boot during restore (iBSS -v)?" VERBOSE_IBSS

    echo ""
    printf "%s4b) Normal Boot Verbose Boot (iBoot -v)%s\n" "${C_BOLD}${C_CYAN}" "${C_RESET}"
    printf "    %sDisplays live kernel/launchd text logs on every normal boot instead of the Apple logo.%s\n" "${C_DIM}" "${C_RESET}"
    ask_yes_no "    Enable verbose boot on normal startup (iBoot -v)?" VERBOSE_IBOOT
}

# -----------------------------------------------------------------------------
# Main execution flow
# -----------------------------------------------------------------------------
main() {
    print_banner
    check_environment

    SELECTED_PROFILE=""
    BOOTROM_MODE=""
    BOOTROM_TAG=""
    VARIANT=""
    VARIANT_SUFFIX=""
    VERBOSE_IBSS="no"
    VERBOSE_IBOOT="no"

    select_profile
    select_bootrom
    select_variant
    select_verbose_options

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

    print_section "Build Configuration Summary"
    printf "  %sProfile%s           : %s\n" "${C_BOLD}" "${C_RESET}" "$(basename "${SELECTED_PROFILE}")"
    printf "  %sBootROM%s           : %s (%s)\n" "${C_BOLD}" "${C_RESET}" "${BOOTROM_TAG}" "${BOOTROM_MODE}"
    printf "  %sVariant%s           : %s\n" "${C_BOLD}" "${C_RESET}" "${VARIANT}"
    printf "  %sRestore iBSS -v%s   : %s\n" "${C_BOLD}" "${C_RESET}" "${VERBOSE_IBSS}"
    printf "  %sNormal iBoot -v%s   : %s\n" "${C_BOLD}" "${C_RESET}" "${VERBOSE_IBOOT}"
    printf "  %sTarget IPSW%s       : %s\n" "${C_BOLD}" "${C_RESET}" "${TARGET_IPSW}"
    printf "  %sDonor IPSW%s        : %s\n" "${C_BOLD}" "${C_RESET}" "${DONOR_IPSW}"
    printf "  %sOutput IPSW%s       : %s%s%s\n" "${C_BOLD}" "${C_RESET}" "${C_CYAN}" "${OUTPUT_PATH}" "${C_RESET}"
    printf "%s================================================================%s\n" "${C_BLUE}" "${C_RESET}"

    local ORIG_DIR="${TMP_WORK}/ipsw_orig"
    local STAGE_DIR="${TMP_WORK}/ipsw_stage"
    local LOCKDOWND_OUT="${TMP_WORK}/lockdownd.hacktivated"
    mkdir -p "${ORIG_DIR}" "${STAGE_DIR}"

    stage "[Stage 1/7] Extracting stock 8A230m IPSW..."
    unzip -q "${TARGET_IPSW}" -d "${ORIG_DIR}"

    # Copy base IPSW layout into staging dir (skip stock RootFS DMG since patch_rootfs writes it)
    python3 - "${ORIG_DIR}" "${STAGE_DIR}" "${rootfs_dmg_name}" <<'PY'
import os, shutil, sys
try:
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
except KeyboardInterrupt:
    sys.exit(130)
PY

    stage "[Stage 2/7] Patching bootchain (iBSS, iBEC, iBoot, LLB)..."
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
    if [[ "${VERBOSE_IBOOT}" == "yes" ]]; then
        bc_args+=(--verbose-iboot)
    fi
    python3 "${LIB_DIR}/patch_bootchain.py" "${bc_args[@]}"

    stage "[Stage 3/7] Patching kernelcache (AMFI + XNU + AppleImage3NORAccess)..."
    python3 "${LIB_DIR}/patch_kernel.py" \
        --profile "${SELECTED_PROFILE}" \
        --ipsw-dir "${ORIG_DIR}" \
        --out-dir "${STAGE_DIR}" \
        --work-dir "${TMP_WORK}" \
        --xpwntool "${XPWNTOOL}"

    stage "[Stage 4/7] Patching RestoreRamdisk (asr, options.plist, baseband strip) & BuildManifest..."
    python3 "${LIB_DIR}/patch_ramdisk.py" \
        --profile "${SELECTED_PROFILE}" \
        --ipsw-dir "${ORIG_DIR}" \
        --out-dir "${STAGE_DIR}" \
        --work-dir "${TMP_WORK}" \
        --xpwntool "${XPWNTOOL}" \
        --hfsplus "${HFSPLUS}"

    stage "[Stage 5/7] Reconstructing Hacktivated 8A293 lockdownd via bsdiff..."
    python3 "${LIB_DIR}/patch_lockdownd.py" \
        --profile "${SELECTED_PROFILE}" \
        --donor-ipsw "${DONOR_IPSW}" \
        --project-dir "${SCRIPT_DIR}" \
        --work-dir "${TMP_WORK}" \
        --dmg "${DMG_TOOL}" \
        --hfsplus "${HFSPLUS}" \
        --output "${LOCKDOWND_OUT}"

    stage "[Stage 6/7] Patching RootFS (fstab, Beta removal, lockdownd, variant payload)..."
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

    stage "[Stage 7/7] Packaging final Custom IPSW (store / zero compression)..."
    rm -f "${OUTPUT_PATH}"
    (
        cd "${STAGE_DIR}"
        zip -q -r -0 "${OUTPUT_PATH}" .
    )

    info "Checking ZIP CRC integrity..."
    unzip -tq "${OUTPUT_PATH}" >/dev/null

    local out_size out_sha256
    out_size="$(stat -f%z "${OUTPUT_PATH}")"
    out_sha256="$(shasum -a 256 "${OUTPUT_PATH}" | awk '{print $1}')"

    printf "\n%s================================================================%s\n" "${C_GREEN}" "${C_RESET}"
    printf "  %s%sBUILD COMPLETE%s\n" "${C_BOLD}" "${C_GREEN}" "${C_RESET}"
    printf "%s================================================================%s\n" "${C_GREEN}" "${C_RESET}"
    printf "  %sOutput%s          : %s%s%s\n" "${C_BOLD}" "${C_RESET}" "${C_CYAN}" "${OUTPUT_PATH}" "${C_RESET}"
    printf "  %sSize%s            : %s bytes\n" "${C_BOLD}" "${C_RESET}" "${out_size}"
    printf "  %sSHA-256%s         : %s\n" "${C_BOLD}" "${C_RESET}" "${out_sha256}"
    printf "  %sRestore iBSS -v%s : %s\n" "${C_BOLD}" "${C_RESET}" "${VERBOSE_IBSS}"
    printf "  %sNormal iBoot -v%s : %s\n" "${C_BOLD}" "${C_RESET}" "${VERBOSE_IBOOT}"
    printf "  %sZIP CRC%s         : %sOK%s\n" "${C_BOLD}" "${C_RESET}" "${C_GREEN}" "${C_RESET}"
    printf "%s================================================================%s\n\n" "${C_GREEN}" "${C_RESET}"

    printf "%sNext Steps (Restore):%s\n" "${C_BOLD}${C_WHITE}" "${C_RESET}"
    printf "  1. Place your iPhone 3GS into %sDFU mode%s.\n" "${C_BOLD}" "${C_RESET}"
    printf "  2. Use %sLegacy iOS Kit%s -> Restore/Downgrade -> Other (Custom IPSW)\n" "${C_CYAN}" "${C_RESET}"
    printf "     and select the generated IPSW above.\n"
    printf "     %s(Or enter pwned DFU manually and run: idevicerestore -e -y -c \"%s\")%s\n" "${C_DIM}" "${OUTPUT_PATH}" "${C_RESET}"

    if [[ "${BOOTROM_MODE}" == "new" ]]; then
        printf "\n%s[IMPORTANT - New Bootrom (359.3.2) Experimental Notice]%s\n" "${C_YELLOW}" "${C_RESET}"
        printf "  Because New Bootrom devices do not support 24Kpwn, this IPSW does\n"
        printf "  NOT include 24Kpwn in LLB. After the restore completes, the device\n"
        printf "  will remain in DFU/Recovery until you either:\n"
        printf "    - Install the %salloc8%s untether exploit into NOR, OR\n" "${C_BOLD}" "${C_RESET}"
        printf "    - Perform a %sTethered Just Boot%s using Legacy iOS Kit.\n" "${C_BOLD}" "${C_RESET}"
    else
        printf "\n%s[Old Bootrom (359.3)]%s\n" "${C_GREEN}" "${C_RESET}"
        printf "  24Kpwn is statically embedded in LLB. The device will boot untethered\n"
        printf "  directly into iOS 4.0 beta 1 after restore completes.\n"
    fi
}

main
