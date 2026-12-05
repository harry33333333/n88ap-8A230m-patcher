# Appsync For iOS 4.0b1 (`8A230m`)

[English](#english) | [简体中文](#简体中文)

---

<a id="english"></a>
## English

This branch (`Appsync`) provides the standalone Debian package **`Appsync For iOS 4.0b1.deb`** for **iOS 4.0 beta 1 (`8A230m`)** on **iPhone 3GS (`iPhone2,1` / `n88ap`)**.

### Package Info
- **File**: `Appsync For iOS 4.0b1.deb` (`266,492` bytes)
- **SHA-256**: `b0ed295be6a118279c94d3b7b83b4f189f7592b6c6e53fd843d470beeca81e91`
- **Package ID**: `com.xnzm.appsync40b1` (`Version: 1.0-1`, `Architecture: iphoneos-arm`)
- **Maintainer / Author**: `Modify by XNZM`
- **Function**: Bypasses `installd` code signature verification on iOS 4.0 beta 1 (`8A230m`) using native `CodeDirectory` SHA-1 hashes, allowing installation of unsigned / fakesigned `.ipa` applications.

### Installation
1. Restore your device using the `AFC2 + Cydia` custom IPSW built from the [`main`](https://github.com/harry33333333/n88ap-8A230m-patcher/tree/main) branch.
2. Transfer `Appsync For iOS 4.0b1.deb` to your iPhone (via AFC2, SSH/SCP, or Cydia AutoInstall `/var/root/Media/Cydia/AutoInstall/`).
3. Install on-device via terminal/SSH:
   ```bash
   dpkg -i "Appsync For iOS 4.0b1.deb"
   ```
   Or tap the `.deb` in **iFile** -> **Installer**, then reboot or respring your device.

---

<a id="简体中文"></a>
## 简体中文

本分支（`Appsync`）仅提供适用于 **iPhone 3GS（`iPhone2,1` / `n88ap`）iOS 4.0 beta 1（`8A230m`）** 的独立插件安装包 **`Appsync For iOS 4.0b1.deb`**。

### 安装包信息
- **文件名**：`Appsync For iOS 4.0b1.deb`（`266,492` 字节）
- **SHA-256**：`b0ed295be6a118279c94d3b7b83b4f189f7592b6c6e53fd843d470beeca81e91`
- **Package ID**：`com.xnzm.appsync40b1`（`Version: 1.0-1`，`Architecture: iphoneos-arm`）
- **作者 / 维护者**：`Modify by XNZM`
- **作用**：专为 iOS 4.0 beta 1 (`8A230m`) 适配的 `installd` 签名绕过补丁（保留原生 `CodeDirectory` SHA-1 哈希），用于在越狱后安装未签名或伪签名的 `.ipa` 应用。

### 安装方法
1. 先使用 [`main`](https://github.com/harry33333333/n88ap-8A230m-patcher/tree/main) 分支工具构建并刷入 **`AFC2 + Cydia`** 定制固件。
2. 将 `Appsync For iOS 4.0b1.deb` 传至设备（可通过 AFC2、SSH/SCP，或放入 `/var/root/Media/Cydia/AutoInstall/` 目录重启自动安装）。
3. 在设备终端或 SSH 中执行：
   ```bash
   dpkg -i "Appsync For iOS 4.0b1.deb"
   ```
   或使用 **iFile** 点击 `.deb` 选择 **安装程序**，安装完成后重启或注销生效。
