# BarKeep

<p align="center">
  <strong>原生轻量、零闪烁、适配现代 macOS（含 macOS 27 <code>MenuBarAgent</code>）的菜单栏图标收纳与浮动状态栏管理工具</strong>
</p>

<p align="center">
  <img alt="Platform" src="https://img.shields.io/badge/Platform-macOS%2014%2B%20%7C%20macOS%2027-blue" />
  <img alt="Language" src="https://img.shields.io/badge/Swift-5.10%2B%20%2F%206-orange" />
  <img alt="UI" src="https://img.shields.io/badge/UI-AppKit%20%2B%20SwiftUI-purple" />
  <img alt="License" src="https://img.shields.io/badge/License-MIT-green" />
</p>

---

## 简介 (Overview)

当 Mac 安装了大量常驻软件后，顶部菜单栏（状态栏）极易堆积数十个图标，甚至被 MacBook 刘海（Notch）或前台应用菜单遮挡。而在新版 **macOS 27** 中，系统使用全新的 `MenuBarAgent` 统一接管了状态栏布局，使传统依赖「超宽透明占位符 (`NSStatusItem.length = 10000`)」的旧方案普遍失效。

**BarKeep** 采用纯原生 **Swift + AppKit + SwiftUI** 构建，零外部第三方依赖，专为现代 macOS 设计：
- **内存级零闪烁显隐**：基于系统原生可见性断言机制在内存中毫秒级实时增减图标，**无需重启 `MenuBarAgent`、无菜单栏空白重刷、不篡改系统磁盘只读配置**。
- **点击位置正下方弹出浮动状态栏**：点击顶部胶囊主开关，即在原生状态栏正下方平滑弹出单行细长的毛玻璃胶囊浮动状态栏，集中展示所有已收纳图标。

---

## 核心特性 (Features)

- **原生级彻底隐藏（同时支持第三方应用与 macOS 系统图标），多显示器同步**
  - 不仅支持收纳任意第三方常驻软件，还支持零闪烁收纳 **macOS 系统原生图标**（Wi-Fi、蓝牙、声音、输入法、电池、显示器、屏幕镜像、密码、天气、时间机器、屏幕共享、控制中心等），退出 BarKeep 时自动无感恢复。
- **跟随鼠标点击位置的毛玻璃「浮动状态栏」**
  - 单击顶部胶囊开关（或滑动滚轮 / 悬停 / 按 `⌃⌥B`），以点击处为中心在原生状态栏正下方弹出单行浮动状态栏。
  - **单击浮动栏图标**：智能唤起对应应用窗口；对于仅有状态栏下拉菜单的小工具（如 Tailscale、Stats 等），自动瞬时唤醒并展开其原生菜单，用完自动重新隐藏。
  - **双击浮动栏图标**：自动唤起目标应用并打开其偏好设置页（`⌘,`）。
- **原生系统流式排版，绝不重叠打架**
  - 使用 macOS 原生 `NSStatusItem` 参与系统状态栏流式布局（无论是刘海屏还是标准外接屏均与系统图标自动对齐、绝不重叠），支持原生的 **按住 `⌘ Command` 键左右拖动** 自由调整前后顺序。
  - **双击顶部主开关**：直接打开 BarKeep 配置页面。
- **可视化双栏图标分配器（告别寻找隐藏竖线）**
  - 无需按住 `⌘` 在拥挤的菜单栏里寻找分隔线，直接在设置面板左右两栏中一键将任意图标移入「顶部常驻」或「下方浮动栏」，并提供一键保留右侧 4 / 7 / 11 个图标的快捷预设。
- **Spotlight 风格菜单栏快速搜索 (`⌃⌥F`)**
  - 随时呼出搜索框，支持中英文模糊检索，键盘 `↑` / `↓` 选择并按 `Enter` 立即触发对应状态栏应用。
- **内置 macOS 菜单栏全局间距调节 & 开机自启**
  - 一键切换系统状态栏图标间距（紧凑 `6pt` / 舒适 `8pt` / 超紧凑 `4pt` / 恢复系统默认），多容纳 30%～50% 的常驻图标；原生支持 `SMAppService` 登录自启。

---

## 交互与快捷键一览 (Shortcuts & Gestures)

| 操作 / 快捷键 | 功能说明 |
| :--- | :--- |
| **单击** 顶部 BarKeep 胶囊图标 | 在点击位置正下方弹出 / 收起浮动状态栏 |
| **双击** 顶部 BarKeep 胶囊图标 | 直接打开 BarKeep 配置页面 |
| **按住 `⌘ Command` 左右拖动** 顶部图标 | 原生调整 BarKeep 在顶部状态栏中的前后排序 |
| **滚轮滑动 / 双指轻扫** 顶部胶囊图标 | 快速切换浮动状态栏展开与收起 |
| **右键点击** 顶部 BarKeep 胶囊图标 | 打开快捷管理菜单（图标分配、搜索、还原、退出） |
| **单击** 浮动栏内的第三方应用图标 | 打开该应用窗口或呼出其原生状态栏菜单 |
| **双击** 浮动栏内的第三方应用图标 | 打开该第三方应用的设置 / 偏好设置页面 (`⌘,`) |
| `⌃ Control + ⌥ Option + B`（或 `⌃⌥Space`） | 全局快捷键：弹出 / 收起浮动状态栏 |
| `⌃ Control + ⌥ Option + F` | 全局快捷键：打开菜单栏图标快速搜索面板 |

---

## 编译与安装 (Build & Install)

### 环境要求
- macOS 14.0+（完整适配至 **macOS 27**）
- Xcode Command Line Tools / Swift 5.10+（无需额外第三方依赖）

### 一键编译并安装到 `/Applications`

```bash
git clone https://github.com/YoYoLikesCiCi/barkeep.git
cd barkeep

# 编译打包并自动安装至 /Applications/BarKeep.app
chmod +x build_app.sh
./build_app.sh --install

# 启动应用
open /Applications/BarKeep.app
```

如果仅需在当前目录生成 `.app` 应用包而不安装到系统应用目录：

```bash
./build_app.sh
open ./BarKeep.app
```

---

## 项目架构 (Project Structure)

```text
barkeep/
├── Package.swift                                  # Swift Package 配置（纯系统原生框架，零外部依赖）
├── build_app.sh                                   # 图标生成、Release 编译、应用包组装与安装脚本
├── scripts/
│   └── generate_icon.swift                        # 纯 Swift 矢量绘制并编码生成高清 AppIcon.icns
├── Resources/
│   └── Info.plist                                 # LSUIElement 无程序坞常驻配置与应用元信息
└── Sources/BarKeep/
    ├── BarKeepApp.swift                           # 应用入口与生命周期管理
    ├── Models/
    │   ├── AppSettings.swift                      # 持久化配置模型与开机自启管理
    │   └── MenuBarItemInfo.swift                  # 状态栏应用及注册表项数据模型
    ├── Core/
    │   ├── MenuBarLayoutStore.swift               # 内存级无闪烁可见性断言引擎与注册表解析
    │   ├── MenuBarManager.swift                   # 顶部防重叠可拖拽胶囊图标、手势与菜单控制
    │   ├── StatusItemScanner.swift                # 运行态图标扫描、智能菜单唤醒与应用设置直达
    │   ├── HotKeyManager.swift                    # Carbon 全局热键监听（免辅助功能权限）
    │   └── SpacingController.swift                # 系统全局状态栏间距调节工具
    └── UI/
        ├── FloatingBarPanel.swift                 # 跟随点击位置的毛玻璃单行浮动状态栏
        ├── QuickSearchPanel.swift                 # Spotlight 风格快速搜索面板
        └── SettingsView.swift                     # 四标签页完整配置与双栏可视化图标分配器
```

---

## 权限说明 (Permissions)

- **免权限即可使用核心功能**：顶部图标收纳隐藏、浮动状态栏展示、窗口类应用唤起、全局快捷键均**不需要**屏幕录制或辅助功能权限。
- **辅助功能权限（可选，推荐开启）**：在「系统设置 → 隐私与安全性 → 辅助功能」中授权后，可解锁：
  1. 像素级读取顶部所有状态栏图标的精确边界以实现紧贴避让；
  2. 点击纯状态栏菜单小工具时自动模拟点击展开其原生菜单；
  3. 双击浮动栏内图标时精准触发目标应用菜单栏中的 `Settings… / 设置…` 项。

---

## English Summary

**BarKeep** is a lightweight, zero-dependency native macOS menu bar organizer written in **Swift, AppKit, and SwiftUI**, engineered for modern macOS releases (including **macOS 27's `MenuBarAgent` architecture**).

- **Zero-Flicker Native Concealment**: Uses in-memory allowlist assertions to hide and reveal status bar items in `< 1ms` without restarting `MenuBarAgent` or blanking the menu bar.
- **Click-Anchored Floating Status Bar**: Summons a sleek frosted-glass horizontal strip right beneath your click cursor to access tucked-away icons, with single-click to open/reveal and double-click to jump straight to an app's Preferences (`⌘,`).
- **Visual Two-Column Allocator & Global Search**: Move items between the native bar and floating bar with one click, adjust global macOS status item spacing, and search any menu bar app via `⌃⌥F`.

## License

Released under the [MIT License](LICENSE).
