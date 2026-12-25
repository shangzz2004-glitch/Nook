<div align="center">

<img src="Assets/suiqu-icon.png" width="118" height="118" alt="Nook App Icon">

<h1>Nook</h1>

<p><strong>项目留在原处，素材随手可取。</strong></p>
<p>面向创作者的原生 macOS 置顶素材悬浮窗 —— 零搬动原文件、移动硬盘离线可看图筛选、跨目录暂存批量拖出。</p>

<p>
  <a href="https://github.com/shangzz2004-glitch/Nook/releases/latest">
    <img src="https://img.shields.io/badge/release-v1.4.0-355B4B?style=flat-square" alt="Release v1.4.0">
  </a>
  <img src="https://img.shields.io/badge/macOS-14%2B%20(Apple%20Silicon%20%26%20Intel)-28342F?style=flat-square&logo=macos&logoColor=white" alt="macOS 14+ Universal">
  <img src="https://img.shields.io/badge/Swift-5%20·%20Zero%20Dependencies-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 5 Zero Dependencies">
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/license-MIT-775B36?style=flat-square" alt="MIT License">
  </a>
</p>

<p>
  <strong>简体中文</strong> · <a href="README_EN.md">English</a>
</p>

<p>
  <a href="#为什么做-nook">设计理念</a> •
  <a href="#核心特性">核心特性</a> •
  <a href="#下载与安装">下载与安装</a> •
  <a href="#快捷键速查">快捷键</a> •
  <a href="#数据与隐私边界">数据安全</a> •
  <a href="#源码构建与测试">源码构建</a>
</p>

<br>

<table>
  <tr>
    <td align="center" width="70%">
      <img src="Assets/preview-main.png" alt="Nook 主窗口（鼠尾草主题）" width="100%">
      <br><sub>主窗口（820×560 · 鼠尾草）— 项目列表、星标/标签、4K 媒体角标与暂存篮</sub>
    </td>
    <td align="center" width="30%">
      <img src="Assets/preview-compact.png" alt="Nook 紧凑悬浮小窗（暖沙主题）" width="100%">
      <br><sub>紧凑悬浮窗（340×430 · 暖沙）— 置顶贴边取用</sub>
    </td>
  </tr>
</table>

</div>

---

## 为什么做 Nook

剪辑、设计与内容制作时，素材往往分散在多层项目目录和几块移动硬盘里。传统素材管理软件通常要求把文件导入封闭数据库，既占额外空间，又容易打断剪映、Premiere、Final Cut Pro 等工程的原始路径引用。

**Nook 采用相反的思路：**

- **不接管、不复制原文件**：关联文件夹只建立轻量本地索引，你的项目目录保持原样。
- **随手呼出，用完收起**：按 `⌃⌥N` 在鼠标附近弹出置顶窗，拖拽素材进目标软件后一键收成桌面小图标。
- **拔掉硬盘也能找素材**：支持按卷 UUID 自动重连、离线缩略图缓存、离线标签与媒体属性筛选。

---

## 核心特性

| 模块 | 能力说明 |
|---|---|
| **快速呼出与悬浮窗** | 默认全局快捷键 `⌃⌥N`（可换 `⌥空格` / `⌘⇧空格` 或关闭），支持靠近鼠标展开并自动避让屏幕边缘；支持始终置顶、正常窗 / 紧凑小窗切换，以及收起为可拖动悬浮小图标。 |
| **多项目与移动硬盘重连** | 按卷 UUID 与卷内相对路径解析目录，监听系统挂载与卸载事件；项目目录改名、移动或换硬盘拷贝后，支持**一键重新定位**，无损保留收藏、标签、星标、浏览位置与暂存篮引用。 |
| **用途标签与素材星标** | 内置 7 组创作预设标签（`空镜` / `口播` / `BGM` / `音效` / `封面` / `定稿` / `待处理`）并支持自定义增删改；支持多选批量打标（含混合态）与离线标记，绝不修改或污染原素材文件。 |
| **原生媒体属性筛选** | 基于 `ImageIO`（正确识别 EXIF 1–8 旋转方向）与 `AVFoundation`（解析 `preferredTransform` 实际宽高与时长）后台异步提取；支持按**方向**（横屏 / 竖屏 / 方形）、**分辨率档位**（`4K+` / `1080p` / `低于1080p`）与**时长**（`<15秒` / `15–60秒` / `>60秒`）组合筛选。 |
| **离线两级缩略图缓存** | 内存 `NSCache` + 磁盘分区持久化缓存（默认上限 2 GiB，LRU 自动淘汰，设置页可查看占用与一键清理）；硬盘离线时，主窗口三视图与暂存篮仍可清晰辨认已缓存的素材画面。 |
| **跨目录素材暂存篮** | 右键或拖入收集不同文件夹、不同项目的素材引用（不搬动原文件），支持多选/框选一键批量拖出到外部软件；清空只移除引用，保留原文件。 |
| **高效浏览与安全整理** | 缩略图 / 文件图标 / 列表三视图 + `Space` Quick Look 预览、逐层目录/全项目浏览、最近新增与最近使用、目录收藏与按项目记住滚动位置；支持 FSEvents 增量局部监听、从访达拖入实际移动（同名自动编号不覆盖）、`⌘Z` 身份校验安全撤销（新建空目录使用 Darwin `rmdir` 防误删）。 |
| **温润浅色与液态玻璃** | 提供鼠尾草、暖沙、石墨、雾玫 4 套配色；支持 macOS 26 原生 Liquid Glass 连续液态玻璃表面，macOS 14 / 15 自动回退原生磨砂材质。 |

---

## 下载与安装

系统要求：**macOS 14 Sonoma 或更高版本**，Universal 通用包同时原生支持 **Apple Silicon** 与 **Intel Mac**。

### 方式一：下载 Universal DMG（推荐）

1. 前往 [GitHub Releases](https://github.com/shangzz2004-glitch/Nook/releases/latest) 下载 `Nook-1.4.0-macOS-Universal.dmg`（及可选 `.sha256` 校验文件）。
2. 双击镜像，将 **Nook.app** 拖入 **Applications（应用程序）** 文件夹。
3. 打开 **Nook**，点击右上角 `＋ → 关联项目文件夹` 选择电脑或移动硬盘中的项目目录。

校验下载完整性（可选）：

```bash
shasum -a 256 -c Nook-1.4.0-macOS-Universal.dmg.sha256
```

> [!NOTE]
> **关于首次打开时的 macOS 安全提示**  
> 本应用目前使用本地临时签名，尚未进行 Apple Developer ID 签名与公证。从网络下载后首次打开可能会被 Gatekeeper 拦截。确认来自本仓库后，可双击一次再前往 **系统设置 → 隐私与安全性 → 仍要打开**，或在终端执行：
> ```bash
> xattr -cr /Applications/Nook.app
> ```

### 方式二：从源码构建

需要 macOS 14+ 与 Xcode Command Line Tools（Swift 6 / Swift 5 语言模式，零第三方依赖）：

```bash
git clone https://github.com/shangzz2004-glitch/Nook.git
cd Nook

# 运行全量自动化检查（39 项测试）
./check.sh

# 构建 Universal 应用包到 dist/Nook.app
./build-app.sh --universal

# 组装并校验 Universal DMG 到 dist/Nook-1.4.0-macOS-通用版.dmg
./build-dmg.sh
```

---

## 快捷键速查

<details open>
<summary><b>展开 / 收起全部快捷键</b></summary>

| 快捷键 | 操作 | 快捷键 | 操作 |
|---|---|---|---|
| `⌃⌥N` | 全局呼出 / 收起（可在设置中修改） | `⌘F` | 搜索当前目录或整个项目 |
| `⌘1` | 显示主窗口 | `⌘⇧F` | 打开筛选面板（星标 / 标签 / 媒体属性） |
| `⌘⇧M` | 收起为悬浮小图标 | `⌘⇧S` | 切换所选素材星标 |
| `⌘B` | 打开素材暂存篮 | `⌘⇧T` | 打开标签子菜单 |
| `⌘O` | 关联项目文件夹 | `Space` | Quick Look 快速预览 |
| `⌘⇧N` | 在当前目录新建文件夹 | `Return` | 重命名单项选中素材 |
| `⌘↑` | 返回上层目录 | `⌘Z` | 撤销本次运行内的移动 / 重命名 / 新建空目录 |
| `⌘A` / `Esc` | 全选 / 取消选择 | `↑ ↓ ← →` | 网格按列移动与列表导航（配 `⇧` 连选） |
| `⌘,` | 打开设置 | `⌘Q` | 退出 Nook |

</details>

---

## 数据与隐私边界

- **本地优先，零云端**：无账户系统、无联网上传、无遥测统计。
- **原文件行为透明**：
  - **只读操作**：关联项目、目录浏览、搜索筛选、星标与标签、媒体属性解析、缩略图缓存、加入/移除暂存篮、取消项目关联、目录重新定位 —— **均不复制、不修改原文件，也不在素材目录写入任何隐藏文件或 xattr**。
  - **真实文件操作**：仅在你主动从访达拖入文件、使用「移动到…」、新建文件夹、重命名或撤销时，才会操作对应硬盘文件；移动遇到同名自动编号，绝不静默覆盖。
- **本地存储路径**：所有索引、配置、标签与缩略图缓存均保存在 `~/Library/Application Support/ProjectShelf`；损坏的用户配置文件会进入保护态并提示，避免静默覆盖。

---

## 源码构建与测试

Nook 完全使用原生 Swift（SwiftUI + AppKit + CoreServices FSEvents + ImageIO + AVFoundation + QuickLookThumbnailing）实现，**零第三方包依赖**。

```text
.
├── Version.xcconfig          # 唯一版本号真源（MARKETING_VERSION / BUILD）
├── Package.swift             # Swift Package（macOS 14+, Swift 5 language mode）
├── Sources/ProjectShelf/     # 应用源码（浏览引擎、增量扫描、媒体提取、两级缩略图缓存、重定位、UI）
├── Checks/                   # 自动化测试套件（17 组核心基线 + 22 项 v1.4.0 专项与故障隔离回归）
├── Assets/                   # 应用图标与演示预览图
├── check.sh                  # 一键编译并运行全部 39 项自动化检查
├── build-app.sh              # Universal Release 编译与本地签名脚本
├── build-dmg.sh              # DMG 打包、只读挂载复验与 SHA-256 生成脚本
└── 产品开发进度.md             # 详细版本迭代、测试覆盖与已知边界记录
```

开发调试时支持隔离环境变量，避免干扰正在运行的正式版本与真实数据：

```bash
NOOK_DATA_DIR=/tmp/nook-dev \
NOOK_DEFAULTS_SUITE=local.projectshelf.dev \
NOOK_DISABLE_HOTKEY=1 \
./dist/Nook.app/Contents/MacOS/ProjectShelf
```

---

## 当前边界与后续方向

详细验证记录见 [产品开发进度.md](产品开发进度.md)。当前版本（v1.4.0）仍保留以下已知边界：

- 撤销栈仅保留在本次运行内，不跨重启持久化；拖出到外部应用后的撤销由接收应用管理。
- 当前为本地临时签名，尚未完成 Apple Developer ID 签名公证及自动更新机制。
- Intel Mac / macOS 14 实机与多设备长时间压测仍待持续补充。
- 极端故障边界：若配置目录在移动事务中途发生真实系统级写入失败进入恢复保护态且开启目录监听，重扫可能会更新内存并覆盖首条报错提示（正常读写及损坏 JSON 隔离路径不触发）。

---

## License

本项目基于 [MIT License](LICENSE) 开源。
