# mac_tools

持续维护的纯原生 Apple Silicon（M 系列芯片）macOS 效率工具箱，采用 **`apps.manifest` 单一清单驱动**，支持 **GitHub Actions 自动构建发布 `.dmg`** 与 **AI Agent 一键发现/安装**。

| ID | 应用 | 目录 | 最低系统 | 核心功能 |
| :--- | :--- | :--- | :---: | :--- |
| `lunacal` | **LunaCal** | [`apps/lunacal`](apps/lunacal) | macOS 14.0+ | 超轻量（<1 MB）原生菜单栏农历、2025–2027 法定休/班标记、全异步月缓存 EventKit 日程与提醒 |
| `cleanlens` | **CleanLens** | [`apps/cleanlens`](apps/cleanlens) | macOS 14.0+ | 原生 macOS 系统数据透视、AI 模型/容器与微信空间清理、应用深度卸载、命令透明预览与 APFS 快照回收 |
| `iced-americano` | **冰美式 (IcedAmericano)** | [`apps/iced-americano`](apps/iced-americano) | macOS 15.0+ | 原生 SwiftUI + Go (mihomo) 高性能 macOS 网络代理客户端 |
| `snaptrans` | **SnapTrans** | [`apps/snaptrans`](apps/snaptrans) | macOS 14.0+ | 超轻量原生截图与划词复制翻译：Apple Vision 神经引擎 OCR、任意 OpenAI/Claude/Gemini/Ollama 流式、多模态识图直译与 CLI 插件 |
| `chatdeck` | **ChatDeck** | [`apps/chatdeck`](apps/chatdeck) | macOS 14.0+ | 原生 macOS 聊天窗口聚合工作台：将 Telegram、QQ、微信、企业微信及任意应用整合进统一窗口，支持未读红点聚合与快捷键切换 |
| `catcursor` | **CatCursor (猫猫光标)** | [`apps/catcursor`](apps/catcursor) | macOS 14.0+ | 原生 CoreGraphics 菜单栏动物光标：8 种动物、120Hz 与 10 FPS 休眠降帧、激光红点/毛线球拖拽、16 款远程桌面兼容与本地音效（基于 [SpaceX-Vision/CatCursor](https://github.com/SpaceX-Vision/CatCursor) MIT，素材致谢 [@bitan_builds](https://x.com/bitan_builds)） |
| `rimestudio` | **RimeStudio (鼠须管配置台)** | [`apps/rimestudio`](apps/rimestudio) | macOS 14.0+ | 原生 macOS 鼠须管（Squirrel / Rime）图形化配置台：一键安装/更新鼠须管本体与雾凇拼音、候选栏所见即所得预览、RGB↔BGR 配色编辑器、应用专属规则、自动备份与 YAML 透视 |

> 完整、实时工具列表以 [`apps.manifest`](apps.manifest) 为准，也可以随时运行 `install.sh --list` 查看。

---

## 🤖 AI Agent 一键安装

直接把下面这句话发给你的 AI 工具（Antigravity / Claude Code / Cursor / Codex 等）即可自动列出或安装，并解除 macOS 隔离限制：

> 请帮我从 https://github.com/barbara012/mac_tools 安装里面的 macOS 工具，参考仓库里的 `AGENTS.md` 和 `install.sh`（可以先 `--list` 看有哪些工具），安装到 `/Applications` 并移除 quarantine 属性。

---

## ⚡ 终端一行命令安装

```bash
# 查看工具箱当前所有可用应用及本机安装状态
curl -fsSL https://raw.githubusercontent.com/barbara012/mac_tools/main/install.sh | bash -s -- --list

# 安装 / 更新全部应用（优先下载 GitHub Release .dmg，自动移除隔离属性；无 Release 时回退本机源码编译）
curl -fsSL https://raw.githubusercontent.com/barbara012/mac_tools/main/install.sh | bash

# 只安装指定应用（支持 ID 或中文别名，如 lunacal / cleanlens / 冰美式）
curl -fsSL https://raw.githubusercontent.com/barbara012/mac_tools/main/install.sh | bash -s -- lunacal cleanlens

# 安装完直接启动
curl -fsSL https://raw.githubusercontent.com/barbara012/mac_tools/main/install.sh | bash -s -- --open lunacal

# 强制从源码本地编译安装
curl -fsSL https://raw.githubusercontent.com/barbara012/mac_tools/main/install.sh | bash -s -- --from-source all
```

---

## 📦 手动下载安装包

前往 [GitHub Releases](https://github.com/barbara012/mac_tools/releases/latest) 直接下载各应用对应的 `*-arm64.dmg` 或合集 `MacTools-arm64.zip`。

双击 `.dmg` 将应用拖入 `Applications`。由于安装包为 Ad-hoc 本地自签名，手动下载后若 macOS 拦截提示「已损坏」或「无法验证开发者」，执行一次以下命令即可（示例）：

```bash
xattr -cr /Applications/LunaCal.app /Applications/CleanLens.app /Applications/冰美式.app
```

---

## 🧩 新增小工具 & 发版流程（维护者指南）

仓库采用可插拔设计，新增第 N 个小工具只需两步，**无需修改 `install.sh`、`scripts/package_all.sh` 或 `.github/workflows/release.yml`**：

1. 将新应用源码放到 `apps/<id>/`（内含遵循规范的 `scripts/bundle_app.sh`，详细规范见 [AGENTS.md](AGENTS.md)）。
2. 在 [`apps.manifest`](apps.manifest) 追加一行注册信息（并在本 README 表格补充一行）。

本地验证与发版命令：

```bash
# 快速校验清单、脚本语法及绝对路径泄漏
bash scripts/package_all.sh --check

# 查看安装器识别到的工具清单
bash install.sh --list

# 本地编译打包单个或全部应用
bash scripts/package_all.sh lunacal
bash scripts/package_all.sh

# 推送代码到 main，再单独推送标签触发 GitHub Actions 自动构建并发布 Release
git push origin main
git tag -a v1.0.1 -m "Release v1.0.1" && git push origin v1.0.1
```

* 源码编译环境要求：Apple Silicon Mac + Xcode Command Line Tools (`swift`)；含 Go 核心的应用额外需要 Go (`brew install go`)。
