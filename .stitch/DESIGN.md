---
name: VoiceSmallASR
colors:
  surface: '#1c1917'
  surface-dim: '#191614'
  surface-bright: '#262320'
  surface-container-lowest: '#141210'
  surface-container-low: '#1f1c1a'
  surface-container: '#211d1a'
  surface-container-high: '#26211e'
  surface-container-highest: '#2e2a27'
  on-surface: '#ededed'
  on-surface-variant: '#a1a1aa'
  inverse-surface: '#f7f6f4'
  inverse-on-surface: '#181512'
  outline: '#2e2a27'
  outline-variant: '#24201d'
  surface-tint: '#d97706'
  primary: '#d97706'
  on-primary: '#141210'
  primary-container: '#2d2318'
  on-primary-container: '#fffbeb'
  inverse-primary: '#f59e0b'
  secondary: '#9e968f'
  on-secondary: '#141210'
  secondary-container: '#26211e'
  on-secondary-container: '#d4cdc5'
  tertiary: '#f59e0b'
  on-tertiary: '#141210'
  tertiary-container: '#382a1c'
  on-tertiary-container: '#fffbeb'
  error: '#ef4444'
  on-error: '#ffffff'
  error-container: '#2d1818'
  on-error-container: '#f87171'
  background: '#141210'
  on-background: '#ededed'
  surface-variant: '#262320'
typography:
  display-md:
    fontFamily: System Sans (SF Pro / PingFang SC)
    fontSize: 22px
    fontWeight: '700'
    lineHeight: 28px
    letterSpacing: -0.02em
  headline-sm:
    fontFamily: System Sans (SF Pro / PingFang SC)
    fontSize: 16px
    fontWeight: '700'
    lineHeight: 22px
    letterSpacing: -0.01em
  title-sm:
    fontFamily: System Sans (SF Pro / PingFang SC)
    fontSize: 15px
    fontWeight: '700'
    lineHeight: 20px
    letterSpacing: '0'
  body-md:
    fontFamily: System Sans (SF Pro / PingFang SC)
    fontSize: 13px
    fontWeight: '500'
    lineHeight: 18px
    letterSpacing: '0'
  body-sm:
    fontFamily: System Sans (SF Pro / PingFang SC)
    fontSize: 12px
    fontWeight: '400'
    lineHeight: 16px
    letterSpacing: '0'
  label-xs:
    fontFamily: System Sans (SF Pro / PingFang SC)
    fontSize: 11px
    fontWeight: '600'
    lineHeight: 14px
    letterSpacing: 0.02em
  code-mono:
    fontFamily: monospace
    fontSize: 11.5px
    fontWeight: '500'
    lineHeight: 15px
    letterSpacing: '0'
rounded:
  xs: 4px
  sm: 8px
  DEFAULT: 12px
  md: 14px
  lg: 16px
  xl: 18px
  full: 9999px
spacing:
  unit: 4px
  xs: 4px
  sm: 8px
  md: 12px
  lg: 16px
  xl: 20px
  2xl: 24px
  gutter: 18px
  sidebar-collapsed: 64px
  sidebar-expanded: 224px
  settings-max-width: 720px
---

# Design System: VoiceSmallASR

> **技术栈说明**：当前仓库为 **Flutter / Dart** 桌面优先跨端应用（`app/pubspec.yaml`，启用 `useMaterial3: true` 与 `cupertino_icons: ^1.0.8`），项目中**不存在 CSS / SCSS 或 Tailwind 配置文件**。全部设计令牌与组件样式定义在 Dart 主题层（`app/lib/src/ui/theme/studio_theme.dart`、`app/lib/src/ui/theme/apple_glass.dart`）及 48 个活跃界面文件与 10 个历史页面文件中。

---

## 1. Visual Theme & Atmosphere

VoiceSmallASR 的目标视觉气质是 **“温润黑曜工作室 × macOS Sequoia Liquid Glass”**（Warm Obsidian Studio meets Apple Liquid Glass）：以低眩光、cinema-grade 的深黑曜石画布 `#141210` 作为默认视觉基底，并在视口左上角铺设极微弱的强调色径向光晕（`7%` 透明度），营造出影音后期软件特有的沉静、专注与专业质感。导航侧栏、媒体搜索胶囊与播放器顶栏通过 `AppleGlassSurface` 的 `20px–26px` 高斯模糊与镜面高光描边悬浮在画布之上，让功能容器既有轻量空气感，又能稳固锚定桌面工作区的视觉层次。

当切换至浅色模式时，画布转为温暖的雪花石膏白 `#F7F6F4`，玻璃层提升不透明度（`92%–96%`）以保证文本对比度；而播放视口本身恒定锁定在深炭影院色阶（`#0D0D0F`–`#18181B`），致敬 IINA 与 Apple TV 的无干扰观影体验。需要客观指出的是，当前已交付代码正处于**“旧版暖灰 Material 3 控件体系向 Apple Glass 体系演进的过渡期”**——导航栏、媒体墙与设置中心顶栏已完成玻璃态与弹性交互升级，但下载页、批量页、多数弹窗与设置表单项仍保留直角或半圆角 Material 形态，造成跨视图与同屏组件间的风格断层。

---

## 2. Color Palette & Roles

### Primary Foundation
| 颜色名称 | 暗色值 | 亮色值 | 语义 Token | 功能角色 |
| :--- | :--- | :--- | :--- | :--- |
| **Dark Obsidian / Warm Alabaster** | `#141210` | `#F7F6F4` | `StudioColors.background` | 根窗口与主画布底色 |
| **Charcoal Stone / Pure Paper** | `#1C1917` | `#FFFFFF` | `StudioColors.surface` | 标准面板、工具条与列表基础表面 |
| **Elevated Basalt / Warm Ivory** | `#262320` | `#FCFBFA` | `StudioColors.surfaceElevated` | 卡片、浮层与空状态徽章表面 |
| **Subtle Slate / Soft Linen** | `#1F1C1A` | `#F0EEE9` | `StudioColors.surfaceSubtle` | 次级嵌套区块与语言标牌底色 |
| **Frosted Obsidian / Frosted Milk** | `#1E1C1A` (`80%`) | `#FFFFFF` (`92%`) | `StudioColors.glassSurface` | `AppleGlassSurface` 默认毛玻璃基底 |
| **Frosted Elevated / Frosted Pearl** | `#262320` (`88%`) | `#FFFFFF` (`96%`) | `StudioColors.glassElevated` | 弹窗与强对比毛玻璃基底（消息中心等） |
| **Floating Sidebar Glass / Warm Mist** | `#161412` (`85%`) | `#F4F2EE` (`93%`) | `StudioColors.glassSidebar` | 左侧悬浮导航面板半透明基底 |
| **Specular Hairline Border** | `#FFFFFF` (`12%`) | `#000000` (`9%`) | `StudioColors.glassBorder` | 玻璃容器 `0.8px–0.9px` 外轮廓描边 |
| **Legacy Warm Chrome Panel / Card / Fill** | `#191614` / `#211D1A` / `#26211E` | `#EFEBE5` / `#FFFFFF` / `#EAE6E0` | `chromePanel` / `chromeCard` / `chromeFill` | 历史遗留暖灰阶容器与填充块 |

### Accent & Interactive
应用支持 6 组全局 `AppThemeAccent` 强调色预设（默认 **暖曜琥珀**），交互状态色（Hover / Subtle / Focus / Wash）围绕主色动态混色派生：

| 预设名称 | Primary (主强调) | Highlight (亮色高亮) | 默认暗色 Focus 胶囊底 | 典型角色 |
| :--- | :--- | :--- | :--- | :--- |
| **暖曜琥珀（默认）** | `#D97706` | `#F59E0B` | `#382A1C` (`#F7E3C2` 亮) | 主 CTA、选中高亮、时间轴进度、播放角标 |
| **极光冰蓝** | `#0284C7` | `#38BDF8` | 动态派生 (`lerp`) | 主题色可选预设 |
| **翡翠青绿** | `#059669` | `#34D399` | 动态派生 (`lerp`) | 主题色可选预设 |
| **紫罗星芒** | `#7C3AED` | `#A78BFA` | 动态派生 (`lerp`) | 主题色可选预设 |
| **赤红玛瑙** | `#E11D48` | `#FB7185` | 动态派生 (`lerp`) | 主题色可选预设 |
| **钛金极简** | `#71717A` | `#A1A1AA` | 动态派生 (`lerp`) | 主题色可选预设 |

- **Deep Amber Wash (`#2D2318` 暗 / `#FBEFDD` 亮)** (`primarySubtle` / `activeSegmentBg`)：激活字幕行微光底色。
- **Deep Obsidian Ink (`#141210`)** (`StudioColors.onPrimary`)：高亮度强调色实心按钮与角标上的前景文字色（注意：与 `ThemeData` 中的 `Colors.white` 存在冲突，见第 7 节）。

### Typography & Text Hierarchy
| 层级角色 | 暗色值 | 亮色值 | Token | 用途 |
| :--- | :--- | :--- | :--- | :--- |
| **Chalk White / Ink Espresso** | `#EDEDED` | `#181512` | `textPrimary` | 主标题、视频名称、核心选项正文 |
| **Zinc Secondary** | `#A1A1AA` | `#71717A` | `textSecondary` | 次级说明、非激活筛选文案 |
| **Warm Parchment Secondary** | `#D4CDC5` | `#3F3933` | `warmTextSecondary` | 侧栏与表单次级高可读文本 |
| **Warm Stone Tertiary** | `#9E968F` | `#6F675F` | `warmTextTertiary` | 分组标题、表单副标题、未选中图标 |
| **Muted Ash / Warm Quaternary** | `#71717A` / `#8A827A` | `#8A8480` / `#857D74` | `textMuted` / `warmTextQuaternary` | 计数角标、底部状态栏、统计数字 |
| **Faint Pebble / Placeholder** | `#7A7269` / `#52525B` | `#958C83` / `#B0A9A1` | `warmTextFaint` / `textPlaceholder` | 提示语、搜索框 Placeholder、时间戳 |

### Functional States
- **Emerald Success (`#10B981`)**：文本前景 `#34D399`（暗）/ `#047857`（亮），柔和底 `#132B20`（暗）/ `#DFF3EA`（亮）——识别成功、依赖就绪状态。
- **Amber Warning (`#F59E0B`)**：柔和底 `#2D2318`（暗）/ `#FCEFD8`（亮）——安全提示与注意事项。
- **Coral Error (`#EF4444`)**：文本前景 `#F87171`（暗）/ `#DC2626`（亮），柔和底 `#2D1818`（暗）/ `#fbe4e4`（亮）——删除操作、丢失媒体遮罩、校验报错。
- **Cobalt Info (`#3B82F6` 暗 / `#1D4ED8` 亮)** (`StudioColors.info`)：提示信息与一般状态指示。

### Fixed Cinema Viewport & Speaker Palette
- **Cinema Stage (`#0D0D0F`)** / **HUD Control Bar (`#18181B`)** / **Cinema Divider (`#2A2A30`)** / **Cinema Ink (`#E4E4E7`)** / **Cinema Muted (`#9A9AA2`)**：不受亮暗主题切换影响的恒定深色播放器视口色板。
- **Speaker Diarization Pills**：`#F59E0B`（琥珀金）、`#3B82F6`（蓝）、`#10B981`（绿）、`#8B5CF6`（紫）、`#06B6D4`（青）、`#EC4899`（粉）。

---

## 3. Typography Rules

### Font Families & Character
- **Primary UI Sans**：`app/pubspec.yaml` 未打包任何自定义字体，也未在 `StudioTheme.getThemeData()` 中声明 `fontFamily` 或 `textTheme`，完全回退到宿主操作系统默认无衬线字体（macOS 为 **SF Pro Display / PingFang SC**，Windows 为 Segoe UI / Microsoft YaHei）。兼具现代苹果原生桌面观感与清晰的中文排印清晰度。
- **Data & Timecode Monospace**：全项目 25 处对文件路径、时长码、字幕时间戳、队列耗时显式使用通用家族名 `fontFamily: 'monospace'`，呈现等宽机械精确感（但当前未配置平台首选等宽栈与表格式数字特性）。

### Hierarchy & Weights
当前活跃界面共出现 **13 个离散字号**（`9, 9.5, 10, 10.5, 11, 11.5, 12, 12.5, 13, 14, 15, 16, 22 px`），主流层级如下：

| 级别 | 字号 | 字重 | 字距 / 行高 | 实际应用组件 |
| :--- | :--- | :--- | :--- | :--- |
| **Page Display** | `22px` | `700` (Bold) | `-0.4` | 设置各子页主标题（通用、语音、AI、翻译） |
| **Hub / AppBar Title** | `16px` | `700` / `600` | `-0.2` / `default` | `VimpoSettingsHubView` 顶栏标题、`AppBarTheme` |
| **Dialog Title** | `14px–15px` | `700` | `default` | 消息中心弹窗、导入视频弹窗、工具路径弹窗 |
| **Control / Form Label** | `13px` | `500`–`700` | `-0.1` (卡片标题) | 按钮文字、设置项标题、卡片影片名、播放器顶栏标题 |
| **Body & Inputs** | `12px–12.5px` | `400`–`700` | `1.35` 行高（消息体） | 输入框正文、弹出菜单项、导航标签、设置描述 |
| **Micro Pills & Metadata** | `10.5px–11.5px` | `500`–`700` | `+0.2`（侧栏分组头） | 筛选胶囊、排序按钮、副标题说明、时码文字 |
| **Mini Badges** | `9px–9.5px` | `600`–`700` | `1.1` 行高 | 未读角标、卡片画质角标 (`HD`)、单字语种标牌 (`日` / `中`) |

### Spacing Principles
- 标题与影片名使用轻微负字距（`-0.1` 至 `-0.4`）收紧紧凑度；侧栏分组小标题使用 `+0.2` 正字距做微弱层级区隔。
- 文本间距密集，桌面控件普遍偏紧凑（`11px–13px` 占主导），面向高效信息密度而非大字号展示页。

---

## 4. Component Stylings

### Buttons
系统中并存两套按钮语法：
1. **Material 3 标准按钮**（155 处调用：`FilledButton` 48、`OutlinedButton` 48、`TextButton` 59）：圆角 `8px`（`TextButton` 为 `6px`），内边距 `16×10px` / `14×10px` / `12×8px`，`13px` `w500`，带 Material 水波纹反馈。
2. **Apple Glass 弹性交互表面**（`AppleInteractiveSurface`）：无水波纹，悬停柔和提亮，按下时以 `110ms easeOutCubic` 微缩至 `0.97`，状态切换 `150ms easeOutCubic`，多用于胶囊按钮与导航项（圆角 `11px–14px`）。

### Cards & Glass Containers
- **悬浮玻璃面板 (`AppleGlassSurface`)**：默认 `14px` 圆角、`blurSigma: 22`、`0.8px` 镜面边框 + 左上至右下斜向微高光渐变。在可滚动的 `SettingsCard` 中为避免叠加重绘，`blurSigma` 主动置为 `0` 且圆角收为 `12px`。
- **媒体库卡片 (`MediaLibraryCard`)**：`16:9` 封面采用 `14px` 外框圆角（`13.2px` 内裁切），悬停时封面以 `220ms` 平滑放大至 `1.03x`，中央淡入 `24px` 圆形磨玻璃播放按钮，右上角浮现快捷删除按钮；下方元数据行依次为链接图标、字幕状态标签、单字语种标牌、行数与等宽时长，最底为单行截断 `13px Bold` 标题。

### Navigation
- **悬浮侧边栏 (`VimpoSidebar`)**：与窗口边缘保持 `10px` 外距的 `18px` 大圆角玻璃卡（`blurSigma: 26`），macOS 顶部预留 `28px` 红绿灯安全区。支持 `224px` 完整模式与 `64px` 图标导轨之间 `220ms easeOutCubic` 平滑伸缩；内部资料库切换卡带有强调色渐变图标方块，激活导航项使用 `16%` 强调色半透明胶囊底与 `28%` 描边。
- **顶栏与分段控制器**：`VimpoPlayerTopBar` 采用 `46px` 高、`16px` 圆角的顶部悬浮玻璃条，居中为 `[影院 | 工作室]` 实心高亮胶囊切换器；`VimpoSettingsHubView` 顶栏贴边通栏（`BorderRadius.zero`），内部承载 `10px` 圆角分段页签条。

### Inputs & Forms
- **全局输入框 (`InputDecorationTheme`)**：填充式底色（暗 `#1C1917` / 亮 `#F5F3EF`），`8px` 圆角边框，聚焦态切换为 `1.5px` 强调色描边；但在设置页局部输入框被覆写为 `6px` 圆角。
- **玻璃搜索与链接胶囊 (`WallView`)**：顶部链接栏为 `42px` 高 `21px` 全圆角玻璃胶囊，筛选搜索框为 `32px` 高 `16px` 圆角玻璃胶囊，剥离默认外框仅保留无边框 `TextField`。
- **下拉选择器（三态并存）**：工具栏与语种切换采用 `PopupMenuButton` + `14px` 现代圆角弹出菜单主题；通用设置封装 `28px` 高 `6px` 圆角 `DropdownButton`；语音与翻译设置、下载页、剪辑页则使用原生无边框或表单 `DropdownButton`。

### Domain-Specific Components
- **IINA 风格影院播放器 (`VimpoPlayerView`)**：支持 `2.5s` 无操作自动淡出的 `48px` 高底部 HUD 控制条（`#CC181512` 半透明底 + `14px` 圆角 + `0.8px` 白透描边），集成 `HighlightScrubber`（含高亮片段标记）、字幕显示模式切换胶囊、静音/倍速下拉菜单与全屏控制；顶部居中附带自适应宽度的玻璃 OSD 状态胶囊；右侧支持 `AnimatedSize` 平滑展开的可检索实时字幕抽屉。
- **应用内消息中心 (`AppMessageCenter`)**：挂载于侧栏的铃铛角标按钮，将后台识别/翻译任务通知从全宽底部 `SnackBar` 收纳至 `16px` 圆角居中玻璃弹窗中。

---

## 5. Layout Principles

### Grid & Structure
- **桌面外壳**：`VimpoSidebar`（固定/可折叠宽度 `64px` 或 `224px` + `10px` 左外距）+ `Expanded` 主内容区，支持 3 套主舞台无刷新切换（影视墙、播放器、统一设置中心）。
- **影视墙网格 (`WallView`)**：通过 `wallColumnCount()` 根据可用宽度以 `kWallMinCardWidth = 220px` 自适应折算为 **1 至 3 列**；卡片宽高比 `16 / 13`，网格内边距 `kWallGridPadding = 20px`，列间距 `kWallGridSpacing = 18px`，行间距 `20px`。
- **设置中心 (`SettingsCenteredBody`)**：遵循 `kSettingsMaxWidth = 720px` 居中限宽单列布局（水平内边距 `28px`，上 `20px`，下 `36px`），避免大屏窗口下表单行过宽失焦。

### Whitespace Strategy
- 计划以 `4px` 为基准单位（`4 / 8 / 12 / 16 / 20 / 24 px`），但实测界面间距存在大量非 4 的倍数偏移（如 `6px` 出现 32 次、`10px` 出现 25 次、`14px` 出现 9 次、`3px` 出现 8 次、`7px` 出现 1 次），且 `WallView` 顶部工具条水平外距 `24px` 与下方卡片网格内边距 `20px` 存在 `4px` 错位。

### Alignment & Visual Balance
- 主体内容一律左对齐；设置页单列居中平衡大屏留白；播放器顶栏通过左右双 `Expanded` 对等撑开，使 `[影院 | 工作室]` 模式胶囊严格水平居中。

### Responsive Behavior & Touch
- **全局桌面断点**：主窗口宽度 `< 840px` 时自动触发侧栏折叠为 `64px` 图标导轨；`>= 840px` 展开为 `224px` 完整侧栏。
- **播放器 HUD 断点**：当播放器控制条宽度 `< 460px` 时自动进入精简 HUD 模式（隐藏逐帧步进与静音快捷钮，收紧时码字号至 `10px` 并压缩间距）。
- **macOS 窗口 Chrome**：`MainFlutterWindow.swift` 启用全尺寸透明标题栏，左上角交通灯红绿灯占区由侧栏顶部 `28px` 间距避让。

---

## 6. Design System Notes for Stitch Generation

### Language to Use
- 描述整体画面时使用：**"floating frosted obsidian glass panels"、"warm obsidian studio canvas"、"hairline specular borders"、"Apple Sequoia desktop chrome"、"high-contrast cinema stage"、"pill-shaped segmented controls"**，不要在 Prompt 中混入 CSS 语法或像素表。

### Color References
- **Obsidian Canvas**: `#141210` | **Charcoal Surface**: `#1C1917` | **Frosted Glass**: `#1E1C1A` (80% opacity with blur)
- **Warm Radiant Amber Accent**: `#D97706` | **Amber Highlight**: `#F59E0B` | **Deep Amber Focus Wash**: `#382A1C`
- **Chalk White Text**: `#EDEDED` | **Warm Parchment Secondary**: `#D4CDC5` | **Warm Stone Muted**: `#9E968F`
- **Cinema Viewport**: `#0D0D0F` | **Cinema HUD Bar**: `#18181B`

### Component Prompts
1. **Media Library Wall**：*"Design a macOS desktop media library grid on a dark obsidian canvas (#141210) with a subtle warm amber glow (#D97706) in the top-left corner. Include a floating translucent capsule search and URL-paste bar at the top, a segmented frosted pill filter bar ('All', 'Pending', 'Original', 'Bilingual'), and a 3-column responsive grid of 16:9 rounded media cards (14px radius) featuring crisp thumbnails, subtle top-left resolution tags, clean metadata badges, and bold single-line titles."*
2. **Floating Glass Sidebar**：*"Create a floating frosted glass vertical navigation sidebar (18px corner radius, 224px wide, 10px window inset) leaving top space for macOS traffic lights. Include a library switcher header card with a warm amber gradient icon badge, grouped navigation items ('Library', 'Now Playing', 'Imports', 'Downloads', 'Settings') with pill-shaped amber-tinted active states, and a compact notification bell badge in the top action row."*
3. **Cinema Player & Transcript Drawer**：*"Design a dark cinema video player screen (#0D0D0F) topped with a floating frosted glass toolbar (16px radius) containing a centered segmented toggle ('Cinema' vs 'Studio'). Overlay a translucent floating bottom playback HUD pill (14px radius) with play/pause, monospace timecode, timeline scrubber with highlight markers, subtitle toggle pill, speed selector, and fullscreen button, paired with a clean collapsible transcript sidebar on the right."*

### Incremental Iteration
- 若基于本系统用 Stitch 生成新页面或重绘旧页面，**优先统一三大基准**：(1) 将所有图标收口为 `CupertinoIcons` 线性/填充体系；(2) 用 `4px` 基准间距与 4 档圆角梯度（`8 / 12 / 14 / 18 px` + 全圆角胶囊）替代零散值；(3) 清除浅色模式与播放器内写死的暖琥珀硬编码，使 `DownloadPage`、设置表单与弹窗融入同一套 Apple Glass 视觉语言。

---

## 7. Design System Inconsistency Audit（现状不一致审计）

以下结论基于对 `studio_theme.dart`、`apple_glass.dart`、`app/pubspec.yaml` 及 **48 个活跃 UI 文件**（排除已标记废弃的 `studio/`、`video_page.dart`、`settings_page.dart`）的逐行扫描与量化统计：

### 7.1 颜色不一致（Color Fragmentation & Contrast Bugs）

| 序号 | 问题类型 | 实测现象与证据位置 | 影响 |
| :--- | :--- | :--- | :--- |
| C1 | **三套中性色 Token 混用** | 活跃 UI 同时引用标准中性色（**158 处**：`textPrimary`/`surface` 等）、遗留暖灰阶（**241 处**：`chromePanel`/`chromeCard`/`chromeFill`/`warmText*`）和玻璃态（**22 处**：`glass*`）。例如 `vimpo_sidebar.dart` 同文件内导航区用 `glassBorder`，底部反馈卡（`L248-250`）与分隔线（`L402`）却用 `chromeCard`/`chromeOutline`。 | 同一容器内出现冷暖灰阶混搭，亮色模式下 `chromeFill`（暖米灰 `#EAE6E0`）与 `glassSurface`（冷白 `#FFFFFF`）色温冲突明显。 |
| C2 | **主按钮前景色 `onPrimary` 互相打架** | `StudioColors.onPrimary` 定义为深黑 `#141210`（`studio_theme.dart:46`），而 `ThemeData.colorScheme.onPrimary` 与 `FilledButtonTheme` 却设为 `Colors.white`（`L311, L374`）；`media_import_dialog.dart:222` 手动覆盖回 `StudioColors.onPrimary`。 | 默认琥珀 `#D97706` 底配白色文字对比度仅约 `3.2:1`（低于 WCAG AA `4.5:1`），且全应用实心按钮同时存在黑字与白字两种风格。 |
| C3 | **Material 3 `ColorScheme` 误映射** | `studio_theme.dart:305` 将 `surfaceContainerHighest` 赋值为亮强调色 `accent.highlight`（如 `#F59E0B` / `#38BDF8`）；`ColorScheme.fromSeed` 未覆写 `secondary`/`surfaceTint` 等槽位；`home_page.dart:3311-3318` 顶角强调色径向渐变铺在暖灰旧 Token 之上。 | 原生 Material 组件（开关、Chip、输入框底色）在极光冰蓝/翡翠青绿等非琥珀主题下，会意外染出高亮强调色或残留暖灰底色。 |
| C4 | **静态初值与 `applyTheme()` 不一致** | `StudioColors.glassSurface` 静态初值为 `0xB81E1C1A`（72%）、`glassElevated` 为 `0xD6262320`（84%）、`glassSidebar` 为 `0xCC161412`（80%）（`studio_theme.dart:178-182`），但 `applyTheme()` 暗色分支写入 `0xCC1E1C1A`、`0xE0262320`、`0xD8161412`（`L260-270`）。 | 若 Widget Test 或独立预览未先调用 `applyTheme()`，玻璃容器透明度与真机运行时不同。 |
| C5 | **硬编码十六进制色与原生 `Colors.*` 绕过主题** | `vimpo_player_view.dart:1739-1909` 直接写死 `Color(0xFFD97706)`（导致字幕切换胶囊图标不随主题变色）、`Color(0xCC181512)`、`Color(0xFF26211E)`、`Color(0xFFEDEDED)`；另有 `settings_widgets.dart:104-110`（`Colors.redAccent`）、`vimpo_ai_settings_view.dart:202-213`（`Colors.amber`）、`feedback_dialog.dart:174`（`Colors.green`）、`vimpo_general_settings_view.dart:1081,1099`、`mode_switch_bar.dart:106`。 | 切换“极光冰蓝”等强调色后播放器 HUD 仍漏出琥珀色；警告/报错胶囊不遵循 `StudioColors.error` / `warning` / `success` 的明暗适配体系。 |

### 7.2 字体与排版不一致（Typography Drift）

| 序号 | 问题类型 | 实测现象与证据位置 | 影响 |
| :--- | :--- | :--- | :--- |
| T1 | **缺少全局 `TextTheme` 与字号阶梯** | `StudioTheme.getThemeData()` 未配置 `textTheme`，48 个活跃文件里全部内联书写 `TextStyle(fontSize: ...)`，共分裂出 **13 个离散字号**（`9, 9.5, 10, 10.5, 11, 11.5, 12, 12.5, 13, 14, 15, 16, 22`）。 | 仅 `.5px` 半像素字号就有 **74 处**（`9.5`×4、`10.5`×13、`11.5`×29、`12.5`×28），视觉层级缺乏清晰梯度（11/11.5/12/12.5/13 几乎肉眼难辨）。 |
| T2 | **同级元素字号/字重漂移** | • 设置子页主标题用 `22px w700`，而 `VimpoSettingsHubView` 顶栏标题为 `16px w700`。<br>• 弹窗标题在 `14px`（`vimpo_general_settings_view.dart:236`）和 `15px w700`（`media_import_dialog.dart:122`、`message_center.dart:181`）间摇摆。<br>• 自定义胶囊按钮文字用 `11.5px w600`（`wall_view.dart:282`），Material 全局按钮用 `13px w500`（`studio_theme.dart:378`）。 | 相邻界面或弹框的标题重量感不统一，按钮文字大小跳变明显。 |
| T3 | **等宽字体栈与数字对齐缺失** | 活跃区 **25 处**时间码/路径统一写成 `fontFamily: 'monospace'`，未指定 macOS `SF Mono` 等优雅等宽字体，也未开启 `FontFeature.tabularFigures()`。 | 播放时码与行号依赖系统通用 fallback；部分非 monospace 数字状态易产生横跳。 |

### 7.3 间距与圆角不一致（Spacing & Border-Radius Drift）

| 序号 | 问题类型 | 实测现象与证据位置 | 影响 |
| :--- | :--- | :--- | :--- |
| S1 | **圆角体系碎片化（20 个离散值）** | 活跃 UI 共有 **20 种圆角**：`2, 3, 4, 6, 7, 8, 9, 10, 11, 12, 13, 13.2, 14, 15, 16, 18, 20, 21, 24, 36`。同属大容器却各自为政：侧栏 `18px`、播放器顶栏/消息弹窗 `16px`、`CardTheme`/`AppleGlassSurface`/封面 `14px`、`SettingsCard`/导入弹窗 `12px`、主题卡片 `10px`、侧栏反馈卡 `8px`。 | 同屏内“极圆（18/21px）与方硬（2/3/6/8px）”并存——尤其 `media_library_card.dart:73,260,306,325` 在 `14px` 封面下方塞入 `2px`/`3px`/`4px` 微型方形标牌，与当前 Liquid Glass 圆润气质反差突兀。 |
| S2 | **分段切换器圆角互不相同** | 三个核心分段胶囊各自写死不同嵌套圆角：<br>• `wall_view.dart:362,370`：外 `16px` / 内 `13px`<br>• `vimpo_player_top_bar.dart:106,265`：外 `16px` / 内 `14px`<br>• `vimpo_settings_hub_view.dart:94,108`：外 `10px` / 内 `7px` | 同为应用级分段导航，在媒体墙、播放器和设置中心看起来像三个不同产品的组件。 |
| S3 | **媒体墙水平对齐差 4px** | `wall_view.dart:227,299` 顶部链接条与搜索筛选栏使用左右外边距 **`24px`**，但下方 `GridView`（`kWallGridPadding`、`L15`）与底部状态栏（`L507`）使用 **`20px`**。 | 上方工具条与下方卡片网格左右边缘无法垂直对齐（肉眼可见 `4px` 阶梯错位）。 |
| S4 | **偏离 4px 基准网格与控件高度无标准** | 活跃 UI `SizedBox` 大量出现非 4 的倍数：**`6px`（32 次）、`10px`（25 次）、`14px`（9 次）、`3px`（8 次）、`2px`（6 次）、`5px`（2 次）、`7px`（1 次）**；网格 `crossAxisSpacing: 18` 与 `mainAxisSpacing: 20` 不一致；控件高度散落为 `28 / 32 / 42 / 46 / 48 px`。 | 节奏略显随意，难以复用统一的 Spacing Token。 |
| S5 | **macOS 折叠导轨与系统红绿灯贴边** | 用户首张附图及 `vimpo_sidebar.dart:58-70` 显示：侧栏 `padding: EdgeInsets.fromLTRB(10, 10, 0, 10)`、收起态宽 `64px`（右边缘达 `x = 74px`）、`_topTrafficLightGap = 28px`，导轨顶部的折叠图标直接落在 macOS 窗口红绿灯（占区至 `y ≈ 26px, x ≈ 70px`）正下方边缘，间距过于逼仄。 | 收起状态下容易给用户“图标被窗口红绿灯压住或贴边拥挤”的观感。 |

### 7.4 组件与图标风格不一致（Component & Iconography Mismatch）

| 序号 | 问题类型 | 实测现象与证据位置 | 影响 |
| :--- | :--- | :--- | :--- |
| K1 | **双图标库严重混用（205 vs 43）** | 活跃 UI 共出现 **205 处 Material `Icons.*`** 与 **43 处 `CupertinoIcons.*`**。甚至单文件内直接混搭：<br>• `vimpo_sidebar.dart`：导航全用 `CupertinoIcons`，底部反馈按钮却用 `Icons.chat_bubble_outline_rounded`（`L255, L386`）。<br>• `wall_view.dart`：搜索/链接/排序用 `CupertinoIcons`，`+ 添加视频` 按钮（`L277`）与空状态用 `Icons.*`。<br>• `vimpo_player_top_bar.dart`：主按钮组用 `CupertinoIcons`，但模式胶囊和“更多”菜单全用 `Icons.*`（`L118-224`）。<br>• `media_library_card.dart`：播放/垃圾桶用 `CupertinoIcons`，元数据链接小标与缺失图用 `Icons.*`（`L177, L382`）。 | 苹果细线圆润风图标与 Material 粗钝几何图标同框，是用户反馈“直来直去很僵硬”的直接原因之一。 |
| K2 | **两种截然不同的交互与弹窗体系** | • 按压反馈：`AppleInteractiveSurface`（12 处，弹簧微缩、无波纹）与原生 `InkWell`（13 处，Material 水波纹）并存。<br>• 弹窗外观：`message_center.dart:152-158` 采用无背景透亮 `Dialog` + `AppleGlassSurface`，而其余 **24 处 `AlertDialog`**（`media_import_dialog.dart`、`vimpo_player_dialogs.dart` 等）均为不透明实底框，且主题中未定义 `dialogTheme`。 | 弹出消息中心时是苹果毛玻璃浮层，弹出导入/重命名/确认框时又退回传统硬边对话框。 |
| K3 | **三套下拉菜单形态并存** | 1. 苹果玻璃胶囊 `PopupMenuButton`（`wall_view.dart:401`、`home_page.dart:3544`）；<br>2. 手工封装的 `28px` 矮方框 `DropdownButton`（`vimpo_general_settings_view.dart:1142`）；<br>3. 原始无容器或表单框 `DropdownButton` / `DropdownButtonFormField`（`vimpo_speech_settings_view.dart:173`、`vimpo_translate_settings_view.dart:215`、`download_page.dart:323`、`editor_page.dart:197`）。 | 如图二所示，弹出菜单内部已切换为白色圆角卡片，但触发器和表单项还保留原生 Flutter 矩形/无框下拉态，缺乏统一苹果原生下拉控件质感。 |
| K4 | **页面代差与局部粗糙细节** | • `DownloadPage`、`FolderBatchPage`（含 `FilterChip`）、`BatchPage`、`EditorPage` 完全停留在早期不透明平铺 Material 风格，与悬浮玻璃侧栏割裂；`WallView` 底部 `32px` 状态栏（`wall_view.dart:505`）仍为实色不透明横条。<br>• `WallView._buildEmptyState`（`wall_view.dart:604-631`）同时渲染了两个功能重复的导入按钮（`选择音频/视频` 与 `导入本地视频`）、两个重复的打开项目按钮（`打开项目` 与 `打开已有项目`）及一个永久禁用的 `导出字幕` 按钮，明显偏臃肿。 | 跨标签切换有明显的“半截现代苹果风 + 半截传统工程面板”拼接感。 |
