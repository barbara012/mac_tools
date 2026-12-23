# mac_tools

三款纯原生 Apple Silicon（M 系列芯片）macOS 效率工具合集，均支持 **GitHub Actions 自动构建发布 `.dmg` 安装包** 与 **AI Agent 一键安装**。

| 应用 | 目录 | 最低系统 | 核心功能 |
| :--- | :--- | :---: | :--- |
| **LunaCal** | [`apps/lunacal`](apps/lunacal) | macOS 14.0+ | 超轻量（<1 MB）原生菜单栏农历、2025–2027 法定休/班标记、全异步月缓存 EventKit 日程与提醒 |
| **CleanLens** | [`apps/cleanlens`](apps/cleanlens) | macOS 14.0+ | 原生 macOS 空间分析、微信空间清理、应用深度卸载与残留精准扫描 |
| **冰美式 (IcedAmericano)** | [`apps/iced-americano`](apps/iced-americano) | macOS 15.0+ | 原生 SwiftUI + Go (mihomo) 高性能 macOS 网络代理客户端 |

---

## 🤖 给同事的 AI Agent 一键安装指令

直接把下面这句话发给你的 AI 工具（Antigravity / Claude Code / Cursor / Codex 等）即可自动安装并解除 macOS 隔离限制：

> 请帮我从 `https://github.com/barbara012/mac_tools`（或 `git@github.com:barbara012/mac_tools.git`）安装里面的 macOS 工具（LunaCal、CleanLens、冰美式），参考仓库里的 `AGENTS.md` 和 `install.sh`，安装到 `/Applications` 并移除 quarantine 属性。

---

## ⚡ 终端一行命令安装

```bash
# 安装全部三款应用（优先下载 GitHub Release .dmg，自动移除隔离属性；若无 Release 则自动本机源码编译）
curl -fsSL https://raw.githubusercontent.com/barbara012/mac_tools/main/install.sh | bash

# 只安装指定应用（支持传多个：lunacal / cleanlens / iced-americano）
curl -fsSL https://raw.githubusercontent.com/barbara012/mac_tools/main/install.sh | bash -s -- lunacal cleanlens

# 安装完直接启动
curl -fsSL https://raw.githubusercontent.com/barbara012/mac_tools/main/install.sh | bash -s -- --open lunacal

# 强制从源码本地编译安装
curl -fsSL https://raw.githubusercontent.com/barbara012/mac_tools/main/install.sh | bash -s -- --from-source all
```

如果仓库设为 **Private（私有）**，请先通过 SSH 克隆后运行安装脚本：

```bash
git clone --depth 1 git@github.com:barbara012/mac_tools.git /tmp/mac_tools && bash /tmp/mac_tools/install.sh
```

---

## 📦 手动下载安装包

前往 [GitHub Releases](https://github.com/barbara012/mac_tools/releases/latest) 直接下载对应的 `.dmg`：

* `LunaCal-arm64.dmg`
* `CleanLens-arm64.dmg`
* `IcedAmericano-arm64.dmg`
* `MacTools-arm64.zip`（三合一合集）

双击 `.dmg` 将应用拖入 `Applications`。由于安装包为 Ad-hoc 本地自签名，手动下载后若 macOS 拦截提示「已损坏」或「无法验证开发者」，执行一次以下命令即可：

```bash
xattr -cr /Applications/LunaCal.app /Applications/CleanLens.app /Applications/冰美式.app
```

---

## 🛠 本地构建与发版

```bash
# 本地编译全部三款应用并生成 DMG + ZIP + SHA256SUMS
bash scripts/package_all.sh

# 推送新版本标签，触发 GitHub Actions 自动编译并发布 Release
git tag v1.0.1 && git push origin v1.0.1
```

* 源码编译环境要求：Apple Silicon Mac + Xcode Command Line Tools (`swift`)；编译「冰美式」额外需要 Go 1.24+ (`brew install go`)。
* AI Agent 详细安装规范见 [AGENTS.md](AGENTS.md)。
