# Third-Party Notices and Licenses

This project (`n88ap-8A230m-patcher`) is licensed under the **GNU General Public License v3.0 (GPL-3.0)** (see `LICENSE`).
It bundles a minimal set of precompiled 64-bit macOS open-source command-line utilities (`bin/macos/`) and a pure open-source Cydia/Telesphoreo bootstrap archive (`resources/Cydia.tar.gz`) containing **zero Apple proprietary files**.

---

## 1. Bundled macOS Toolchain (`bin/macos/`)

All three binaries in `bin/macos/` are universal 64-bit macOS (`x86_64` + `arm64`) executables sourced from the open-source **xpwn** project (as maintained and built by **Legacy iOS Kit**). They link exclusively against macOS system libraries (`/usr/lib/libSystem.B.dylib`, `/usr/lib/libz.1.dylib`, and `/usr/lib/libbz2.1.0.dylib`).

| Binary | Project / Origin | License | Upstream Source Repositories |
| :--- | :--- | :--- | :--- |
| `bin/macos/xpwntool` | `xpwn` (planetbeing) / `daibutsuCFW` / `Legacy-iOS-Kit` | GNU GPL-3.0 | https://github.com/planetbeing/xpwn <br> https://github.com/LukeZGD/Legacy-iOS-Kit |
| `bin/macos/dmg` | `xpwn` (`dmg` tool by planetbeing) / `Legacy-iOS-Kit` | GNU GPL-3.0 | https://github.com/planetbeing/xpwn <br> https://github.com/LukeZGD/Legacy-iOS-Kit |
| `bin/macos/hfsplus` | `xpwn` (`hfs` tool by planetbeing) / `Legacy-iOS-Kit` | GNU GPL-3.0 | https://github.com/planetbeing/xpwn <br> https://github.com/LukeZGD/Legacy-iOS-Kit |

---

## 2. Bundled Open-Source Cydia Bootstrap (`resources/Cydia.tar.gz`)

`resources/Cydia.tar.gz` contains strictly open-source jailbreak and UNIX userland packages from the **Telesphoreo** distribution for armv7 iOS 4. Every entry was audited against stock iOS 4.0 beta 1 (`8A230m`) and iOS 4.0 GM (`8A293`) RootFS file trees to verify **0 Apple system files** are included.

| Package(s) | Description | License | Upstream Source |
| :--- | :--- | :--- | :--- |
| `cydia`, `cydia-sources`, `uikittools` | Cydia package manager GUI and UIKit helper utilities by Jay Freeman (saurik) | GNU GPL-3.0 | https://git.saurik.com/cydia.git <br> https://github.com/saurik/cydia |
| `dpkg` | Debian package management system | GNU GPL-2.0+ | https://git.dpkg.org/git/dpkg/dpkg.git |
| `apt7-lib`, `apt7-key` | Advanced Package Tool (APT) libraries and keyring management | GNU GPL-2.0+ | https://salsa.debian.org/apt-team/apt |
| `bash` | GNU Bourne-Again SHell | GNU GPL-3.0+ | https://www.gnu.org/software/bash/ |
| `coreutils-bin` | GNU Core Utilities | GNU GPL-3.0+ | https://www.gnu.org/software/coreutils/ |
| `diffutils`, `findutils`, `grep`, `sed`, `tar`, `gzip` | GNU standard UNIX utilities | GNU GPL-3.0+ | https://www.gnu.org/software/ |
| `bzip2` | bzip2 block-sorting file compressor | BSD-style | https://sourceware.org/bzip2/ |
| `lzma` | LZMA compression utilities | Public Domain / GNU LGPL-2.1+ | https://tukaani.org/xz/ |
| `ncurses`, `readline` | Terminal handling and line editing libraries | MIT / GNU GPL-3.0+ | https://invisible-island.net/ncurses/ <br> https://www.gnu.org/software/readline/ |
| `pcre` | Perl Compatible Regular Expressions library | BSD-3-Clause | https://www.pcre.org/ |
| `apr-lib` | Apache Portable Runtime library | Apache-2.0 | https://apr.apache.org/ |
| `gnupg` | GNU Privacy Guard | GNU GPL-3.0+ | https://gnupg.org/ |
| `pam`, `pam-modules` | OpenPAM pluggable authentication modules | BSD-3-Clause | https://www.openpam.org/ |
| `darwintools`, `diskdev-cmds`, `shell-cmds`, `system-cmds`, `base`, `profile.d`, `essential`, `firmware-sbin` | Open-source Darwin / APSL & Telesphoreo base environment | APSL-2.0 / BSD / GPL | https://opensource.apple.com/ <br> https://git.saurik.com/telesphoreo.git |

---

## 3. Binary Diff Patch (`patches/lockdownd_8A293.bsdiff`)

`patches/lockdownd_8A293.bsdiff` (205 bytes) is a pure BSDIFF40 binary delta containing only the 4-byte activation bypass branch patch and its corresponding 20-byte CodeDirectory page SHA-1 update. It contains **no Apple proprietary code or data** and requires the user to supply their own official `iPhone2,1_4.0_8A293_Restore.ipsw` locally at build time.
