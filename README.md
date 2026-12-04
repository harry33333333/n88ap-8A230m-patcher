# n88ap-8A230m-patcher

[English](#english) | [简体中文](#简体中文)

---

<a id="english"></a>
## English

An automated, interactive, out-of-the-box macOS custom firmware (IPSW) builder for **iPhone 3GS (`iPhone2,1` / `n88ap`) running iOS 4.0 beta 1 (`8A230m`)**, licensed under **GNU GPL-3.0**.

All patches in this project have been **verified on real iPhone 3GS (`iPhone2,1`) hardware**, including clean restore via `idevicerestore` / Legacy iOS Kit, untethered 24Kpwn boot (Old Bootrom), Hacktivation, Beta expiration removal, Baseband preservation, AFC2 root access, and fully functional Cydia post-stash initialization.

### Key Features & Hardware-Verified Fixes
1. **Complete Bootchain Patching (`iBSS`, `iBEC`, `iBoot`, `LLB`)**: Preserves the original `bl image3ValidateSignature` call and patches all 5 IMG3 validation sites (`PROD`, `SEPO`, `CEPO`, `ECID`, and RSA failure return) to `00200020` (`movs r0, #0; movs r0, #0`). Supports **Old Bootrom (359.3)** with static `24Kpwn` (`-xn8824k`) and **New Bootrom (359.3.2) [Experimental]**. Optional `-v` verbose boot for restore `iBSS` only (normal `iBoot` remains stock).
2. **Full Kernelcache Patching (`kernelcache.release.n88`)**:
   - `AMFI::start()` 5 boot-arg bypass gates
   - `AMFI` MAC callbacks (`vnode_check_signature`, `cs_enforcement`, `run_invalid`)
   - `XNU` `cs_invalid_page` and `_PE_i_can_has_debugger`
   - `AppleImage3NORAccess` 3 IMG3 certificate/tag/RSA checks (fixes `0xe00002e2` NOR flash rejection during restore)
3. **In-Place `asr` Patching (No Modern `ldid`)**: Applies the 10-byte image verification bypass in-place and recomputes the 20-byte SHA-1 hash for page `0x12` directly inside the original iOS 4.0 `CodeDirectory` (`ver=0x20100`, `__LINKEDIT.vmsize=0x7000`), avoiding modern `ldid` incompatibilities that break `asr` launch.
4. **Clean `bsdiff` Hacktivation (`lockdownd`)**: Extracts stock `/usr/libexec/lockdownd` from your own official iOS 4.0 GM (`8A293`) IPSW and applies a tiny 205-byte `patches/lockdownd_8A293.bsdiff` delta via macOS `/usr/bin/bspatch`, preserving native `ver=0x20100` code signature structure with zero copyrighted binaries in the repository.
5. **RootFS & Cydia Stash Fix**:
   - Removes `nosuid,nodev` from `/private/var` in `/private/etc/fstab` (`/ -> rw 0 1`, `/private/var -> rw 0 2`) so Cydia keeps root setuid privileges after stashing `/Applications` to `/var/stash`.
   - Removes `ReleaseType = Beta` from `SystemVersion.plist` to disable Beta expiration.
   - Strips `05.13.03` baseband firmware from `RestoreRamdisk`, sets `UpdateBaseband = false` and `SystemPartitionSize = 800`, and adds `SupportedProductTypes = ["iPhone2,1"]` to `BuildManifest.plist` for modern `idevicerestore` compatibility.
   - Optional **AFC2** and audited pure open-source **Cydia** bootstrap (`resources/Cydia.tar.gz`).

### Requirements
- **macOS** (Intel `x86_64` or Apple Silicon `arm64`, Python 3, built-in `/usr/bin/bspatch`, `zip`, `unzip`, `shasum`). Required open-source tools (`xpwntool`, `dmg`, `hfsplus`) are bundled under `bin/macos/`.
- **Two official stock IPSW files** (you must obtain these yourself; this tool never downloads Apple firmware):
  1. **`iPhone2,1_4.0_8A230m_Restore.ipsw`** (iPhone 3GS iOS 4.0 beta 1)
     - SHA-1: `42a709a74393c0982e254f09bc0413a56bf18e83`
     - SHA-256: `307d051f50ea05a4703f5b30d801d8ee5bb8fd4230f27659c0838bf6353de750`
  2. **`iPhone2,1_4.0_8A293_Restore.ipsw`** (iPhone 3GS iOS 4.0 GM, used to extract stock `lockdownd`)
     - SHA-1: `e065245874c73510ceb8fa4bd9388b60d46eb252`
     - SHA-256: `ef4ab9490e5ad2581d83f55fe84da9362230d300b9a327a5935ef91640716f72`

### Quick Start
```bash
git clone https://github.com/harry33333333/n88ap-8A230m-patcher.git
cd n88ap-8A230m-patcher
./build.sh
```
Follow the interactive prompts to:
1. Select the firmware profile (`iPhone 3GS - iOS 4.0 beta 1 (8A230m)`).
2. Choose BootROM type (`Old Bootrom 359.3` or `New Bootrom 359.3.2 [Experimental]`).
3. Choose variant (`Base`, `AFC2`, or `AFC2 + Cydia`).
4. Choose whether to enable `-v` verbose restore output in `iBSS`.
5. Pick your stock `8A230m` and `8A293` IPSW files via the macOS Finder popup (if you cancel Finder, the script seamlessly falls back to terminal drag-and-drop input) and automatically verify SHA-1/SHA-256 hashes.

The finished custom IPSW is saved to `./out/`. Any leftover temporary files in `./tmp_work/` are automatically cleaned on startup and exit.

### Flashing Guide
#### Option A: Legacy iOS Kit (Recommended)
1. Put your iPhone 3GS into **DFU mode** and connect via USB.
2. Launch [Legacy iOS Kit](https://github.com/LukeZGD/Legacy-iOS-Kit).
3. Navigate to: `Restore/Downgrade` -> `Other (Custom IPSW)`.
4. Select the generated IPSW from `./out/`. Legacy iOS Kit will automatically place the device into pwned DFU (`limera1n`) and restore via `idevicerestore`.

#### Option B: Manual `idevicerestore`
After putting your iPhone 3GS into **pwned DFU mode** (e.g., via `ipwnder_lite` / `gaster`):
```bash
idevicerestore -e -y -c ./out/Custom_iPhone2,1_4.0b1_8A230m_OldBR_AFC2_Cydia.ipsw
```

### New Bootrom (`359.3.2`) Notice
New Bootrom iPhone 3GS units (`iBoot-359.3.2`) are patched against `24Kpwn`. Selecting **New Bootrom [Experimental]** skips `-xn8824k` and repacks `LLB` cleanly with the 5 signature check patches only. After restoring the IPSW, your device will **not** boot untethered on its own; you must either:
- Install the **`alloc8`** untether exploit into NOR, or
- Perform a **Tethered Just Boot** using Legacy iOS Kit.

### Roadmap: AppSync Support
An `appsync_patch` extension hook is reserved in `profiles/iPhone2,1_8A230m.json` and `lib/patch_rootfs.py` (disabled by default) for future verified iOS 4.0 beta 1 `installd` AppSync support.

### Legal & Disclaimer
- This project is distributed under the **GNU GPL-3.0** license for educational, preservation, and security research purposes.
- **No Apple proprietary binaries, firmware images, or copyrighted assets are included in this repository or its releases.** Users must provide their own legally obtained stock IPSW files.
- Use at your own risk. Modifying device firmware can cause data loss; back up your device before restoring.
- See `THIRD_PARTY_NOTICES.md` for full open-source attribution and upstream repositories.

---

<a id="简体中文"></a>
## 简体中文

专为 **iPhone 3GS（`iPhone2,1` / `n88ap`）iOS 4.0 beta 1（`8A230m`）** 打造的自动化交互式自制固件（Custom IPSW）构建工具。采用 **GNU GPL-3.0** 协议，内置精简的 64 位 macOS 开源工具链，**即开即用**。

本项目全部补丁方案均已通过 **iPhone 3GS 实机验证**，完整支持 Legacy iOS Kit / `idevicerestore` 一键恢复、Old Bootrom 24Kpwn 免引导启动、绕过激活（Hacktivation）、去除 Beta 过期限制、保留基带不升级、AFC2 根目录访问以及 Cydia 初始化（含 Stash 迁移后完整 root 权限）。

### 核心特性与实机验证修复
1. **完整引导链补丁（`iBSS` / `iBEC` / `iBoot` / `LLB`）**：保留原版 `bl image3ValidateSignature` 调用，精准修补 `PROD` / `SEPO` / `CEPO` / `ECID` 与 RSA 失败返回共 5 处校验为 `00200020`。支持 **Old Bootrom (359.3)** 静态封装 `24Kpwn`（`-xn8824k`）及 **New Bootrom (359.3.2) [实验性]** 分支；支持仅对恢复阶段 `iBSS` 开启 `-v` 详细日志（正常开机 `iBoot` 保持默认）。
2. **完整内核补丁（`kernelcache.release.n88`）**：
   - `AMFI::start()` 5 处 boot-arg 门控补丁
   - `AMFI` 3 个 MAC 回调（`vnode_check_signature`、`cs_enforcement`、`run_invalid`）
   - `XNU` `cs_invalid_page` 与 `_PE_i_can_has_debugger`
   - `AppleImage3NORAccess` 3 处证书/标签/RSA 校验补丁（彻底解决刷写 24Kpwn `LLB` 时的 `0xe00002e2` 报错）
3. **`asr` 原位补丁（严禁新版 `ldid` 重签）**：原位修改 10 字节签名验证跳转并重算第 `0x12` 页 20 字节 SHA-1 写回原有 `CodeDirectory`（完整保留 iOS 4.0 原生 `ver=0x20100` 与 `__LINKEDIT.vmsize=0x7000`），避免新版 `ldid` 破坏老系统可执行结构。
4. **基于 `bsdiff` 的无版权依赖 Hacktivation（`lockdownd`）**：构建时自动从用户本地提供的官方 iOS 4.0 GM（`8A293`）IPSW 中解密提取原生 `lockdownd`，通过 macOS 自带 `/usr/bin/bspatch` 应用仅 205 字节的 `patches/lockdownd_8A293.bsdiff` 差分补丁还原（保持原生 `ver=0x20100`），仓库内零苹果闭源二进制。
5. **RootFS 与 Cydia 权限修复**：
   - 修改 `/private/etc/fstab` 为 `/ -> rw 0 1`、`/private/var -> rw 0 2`（移除 `/private/var` 的 `nosuid,nodev`），彻底解决 Cydia 首次 Stash 迁移至 `/var/stash` 后丧失 root 权限的问题。
   - 仅移除 `SystemVersion.plist` 中的 `ReleaseType = Beta`，消除测试版过期弹窗。
   - 剥离 `RestoreRamdisk` 中的 `05.13.03` 基带固件并设置 `UpdateBaseband = false`、`SystemPartitionSize = 800`；在 `BuildManifest.plist` 顶层补齐 `SupportedProductTypes = ["iPhone2,1"]` 以兼容新版 `idevicerestore`。
   - 可选注入 **AFC2** 与经严格差集审计的纯开源 **Cydia** 环境（`resources/Cydia.tar.gz`，零苹果原生文件）。

### 运行环境与准备文件
- **系统环境**：macOS（支持 Intel `x86_64` 与 Apple Silicon `arm64`，需具备 Python 3 及系统自带 `bspatch`/`zip`/`unzip`/`shasum`）。`xpwntool`、`dmg`、`hfsplus` 已内置在 `bin/macos/` 目录，无需额外编译或安装。
- **需自行准备的两份官方原版 IPSW**（本工具不自动下载任何苹果固件）：
  1. **`iPhone2,1_4.0_8A230m_Restore.ipsw`**（iPhone 3GS iOS 4.0 beta 1 原版固件）
     - SHA-1：`42a709a74393c0982e254f09bc0413a56bf18e83`
     - SHA-256：`307d051f50ea05a4703f5b30d801d8ee5bb8fd4230f27659c0838bf6353de750`
  2. **`iPhone2,1_4.0_8A293_Restore.ipsw`**（iPhone 3GS iOS 4.0 正式版官方固件，用于提取原生 `lockdownd`）
     - SHA-1：`e065245874c73510ceb8fa4bd9388b60d46eb252`
     - SHA-256：`ef4ab9490e5ad2581d83f55fe84da9362230d300b9a327a5935ef91640716f72`

### 快速开始
```bash
git clone https://github.com/harry33333333/n88ap-8A230m-patcher.git
cd n88ap-8A230m-patcher
./build.sh
```
按终端纯英文交互提示依次选择：
1. 目标固件配置（`iPhone 3GS - iOS 4.0 beta 1 (8A230m)`）；
2. BootROM 类型（`Old Bootrom 359.3` 或 `New Bootrom 359.3.2 [Experimental]`）；
3. 固件变体（`Base` / `AFC2` / `AFC2 + Cydia`）；
4. 是否开启恢复盘 `iBSS` 的 `-v` 详细日志；
5. 在弹出的 macOS Finder 窗口中依次点选官方 `8A230m` 与 `8A293` IPSW（若点击取消或弹窗不可用，将自动无缝回退至终端拖拽路径输入模式），脚本会自动完成 SHA-1 / SHA-256 及内部文件校验。

最终生成的定制固件保存在 `./out/` 目录中；每次启动与退出时会自动清理 `./tmp_work/` 临时工作区与残留挂载点。

### 刷机步骤
#### 方式一：使用 Legacy iOS Kit（推荐）
1. 将 iPhone 3GS 进入 **DFU 模式** 并连接电脑。
2. 运行 [Legacy iOS Kit](https://github.com/LukeZGD/Legacy-iOS-Kit)。
3. 依次选择：`Restore/Downgrade` -> `Other (Custom IPSW)`。
4. 选择 `./out/` 目录下生成的定制 IPSW，Legacy iOS Kit 会自动引导进入 pwned DFU（`limera1n`）并完成恢复。

#### 方式二：手动使用 `idevicerestore`
先通过 `ipwnder_lite` / `gaster` 将设备引导至 **pwned DFU 模式**，再执行：
```bash
idevicerestore -e -y -c ./out/Custom_iPhone2,1_4.0b1_8A230m_OldBR_AFC2_Cydia.ipsw
```

### New Bootrom（`359.3.2`）说明
New Bootrom 机型（`iBoot-359.3.2`）硬件已修复 `24Kpwn` 漏洞。选择 **New Bootrom [Experimental]** 时，脚本会跳过 `-xn8824k`，仅对 `LLB` 应用 5 处引导校验补丁并按原版 IV/Key 重新加密封装。刷机完成后设备无法直接免引导开机，需自行：
- 配合 **`alloc8`** 将无引导漏洞写入 NOR，或
- 使用 Legacy iOS Kit 执行 **Tethered Just Boot** 引导开机。

### 后续计划：AppSync 扩展
项目已在 `profiles/iPhone2,1_8A230m.json` 与 `lib/patch_rootfs.py` 中预留 `appsync_patch` 扩展钩子（默认关闭），待完成实机测试后将补充 iOS 4.0 beta 1 专用 AppSync 补丁支持。

### 法律与免责声明
- 本项目基于 **GNU GPL-3.0** 协议开源，仅用于经典设备系统保存、技术学习与安全研究。
- **本仓库及 Release 附件中不包含任何苹果公司受版权保护的固件文件、镜像或闭源二进制**，所有苹果原始组件均需由用户在本地使用自备官方 IPSW 提取与生成。
- 刷机存在数据丢失风险，请在操作前做好重要数据备份；使用本工具产生的一切后果由使用者自行承担。
- 第三方开源组件协议与上游源码仓库详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
