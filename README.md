# 🚗 DeskWiper（桌面雨刷）

一款好玩、轻量、原生 **Swift + SwiftUI + AppKit** 打造的 macOS 菜单栏趣味小工具——让你的 Mac 桌面长出拟真汽车雨刷，一边刮净随机掉落的桌面污垢，一边实时推挤整理桌面图标。

![DeskWiper 演示动画](assets/demo.gif)

---

## ✨ 核心特性

- **隐藏式拟真汽车雨刷**：平时底座与雨刷完全收起、不占桌面；触发时从屏幕底部平滑升起，支持 **同向双刷 / 对开双刷 / 单臂大弧** 三种样式，刮完自动缩回隐藏。
- **GPU 硬件加速 60fps 动效**：采用 `CALayer` 预渲染与 GPU 旋转合成，搭配 **喷玻璃水泡沫、屏幕水珠、扇形水痕** 与内置 `AVAudioEngine` 程序化音效（橡胶摩擦 / 喷水 / 图标碰撞），零外部素材依赖。
- **双运行模式**：
  - **真实整理模式**：实时推动 Finder 桌面上的真实图标并按网格自动对齐到边缘（支持 **边缘对齐 / 纯物理弧形** 与 **一键撤销恢复原位**）。
  - **纯娱乐模式**：在已有桌面图标原位叠加 GPU 虚拟分身，雨刷扫过时旋转弹飞、弹性碰撞并在结束后飞回原位，**完全不改动真实文件位置**，不受 Finder 排序方式限制。
- **随机桌面污垢（解压玩法）**：运行期间不定时在桌面随机掉落 **落叶、泥点、灰尘水渍、小飞虫** 与低概率彩蛋 **鸟屎**，直到被雨刷扫过才会被彻底刮净（待机零 CPU 占用）。
- **汽车雨刷档位 & 多种触发**：
  - 自动档位：**`OFF` / `INT` 间歇 / `LO` 低速 / `HI` 高速**，支持「仅电脑空闲时自动刮」。
  - 手动触发：菜单栏面板点击、**右键（或 Option+点击）菜单栏图标直接刮一下**、全局快捷键 **`⌘⇧W`**。
- **双图层可选**：默认位于桌面层（不遮挡工作窗口），也可在偏好设置切换为置顶演示层。

---

## 🚀 本地构建与运行

### 环境要求
- macOS 13.0+
- Xcode Command Line Tools（Swift 5.9+）

### 一键打包 `.app`
```bash
git clone https://github.com/xuzhongping/DeskWiper.git
cd DeskWiper
./scripts/build_app.sh
open dist/DeskWiper.app
```

也可以将生成的 `dist/DeskWiper.app` 拖入 `/Applications` 目录长期使用，并在 **偏好设置 → 常规与触发** 中开启开机自启。

---

## 💡 使用提示

1. **真实整理模式权限**：首次使用「真实整理」模式时，macOS 会提示允许 DeskWiper 控制 Finder（用于读取和更新桌面图标坐标）；若右键桌面关闭「使用叠放」并将排序方式设为「无」，推挤效果最丝滑。
2. **纯娱乐模式**：无需关闭 Finder 自动排序，也不会申请录屏或辅助功能权限。

---

## 📁 项目结构

```text
DeskWiper/
├── Package.swift
├── Sources/DeskWiper/
│   ├── DeskWiperApp.swift         # 菜单栏入口与窗口管理
│   ├── Models.swift               # 配置模型与枚举定义
│   ├── WiperEngine.swift          # 物理推挤、定时器、污垢与快捷键引擎
│   ├── WiperOverlayWindow.swift   # GPU 硬件加速雨刷/水滴/污垢渲染层
│   ├── FinderDesktopService.swift # Finder 真实桌面图标读写服务
│   ├── SoundEngine.swift          # AVAudioEngine 程序化音效合成
│   ├── PopoverView.swift          # 菜单栏毛玻璃控制面板
│   └── SettingsView.swift         # 原生偏好设置窗口
├── scripts/
│   ├── build_app.sh               # Release 编译、图标生成与 .app 打包脚本
│   └── render_demo.swift          # 演示动画渲染脚本
└── assets/
    ├── demo.gif
    └── demo.mp4
```

## 📄 License

[MIT](LICENSE)
