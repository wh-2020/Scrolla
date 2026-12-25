# Scrolla — iOS 原生小说阅读器产品需求文档（PRD）

> **产品名称**：Scrolla  
> **平台与技术栈**：iOS 27.0+（深度适配 Liquid Glass 质感）· Swift 6 · SwiftUI · UIKit (TextKit 2 / CoreText / UIPageViewController) · SwiftData · Keychain  
> **文档版本**：v1.0  

---

## 1. 项目概述与产品定位

### 1.1 产品定位
**Scrolla** 是一款基于 iOS 原生技术栈打造的轻量级、高颜值本地电子书与长篇小说阅读器，主打**现代毛玻璃视觉体验**、**深度 EPUB 解析（双模式阅读）**与**微软 Azure 神经网络 AI 听书**。

### 1.2 对标参考
- **[Aminark/legado-ios（小浣熊阅读）](https://github.com/Aminark/legado-ios)**：借鉴其纯 Swift/SwiftUI 架构、EPUB 双模式（原书排版 / 纯文本重排）思路、书架分组及音量键翻页等重度网文阅读习惯。
- **Apple Books（苹果图书）**：借鉴其原生毛玻璃浮层交互、丝滑的翻页动效与系统级日夜主题联动。
- **微信读书**：借鉴其精细化中文排版（首行缩进、标点挤压、自定义字体）与流畅的听书高亮跟随体验。

---

## 2. 技术栈与视觉设计规范

### 2.1 原生技术选型
| 模块 | 技术方案 | 说明 |
| :--- | :--- | :--- |
| **开发语言与框架** | Swift 6 + SwiftUI + UIKit 桥接 | 100% iOS 原生开发；主界面与设置页使用 SwiftUI；高频交互场景（百万字长文本渲染、仿真翻页、精细手势控制）桥接 UIKit（TextKit 2 / CoreText / `UIPageViewController`）以保证 120Hz ProMotion 满帧流畅度。 |
| **系统版本要求** | iOS 17.0+ | 最低支持 iOS 17.0；针对 iOS 26+ 做专属 Liquid Glass 材质分层适配。 |
| **本地持久化** | SwiftData + FileManager + Keychain | SwiftData 存储书架元数据、阅读进度、书签、划线笔记与分组；本地沙盒目录存储解压后的 EPUB 资源与 TTS 音频缓存；iOS Keychain 安全加密存储 Azure Speech API Key。 |
| **网络与音频** | URLSession + AVFoundation + MediaPlayer | 直连微软 Azure TTS REST API；`AVAudioPlayer` / `AVAudioEngine` + `AVAudioSession (.playback)`；`MPNowPlayingInfoCenter` & `MPRemoteCommandCenter` 集成锁屏/灵动岛/耳机控制。 |

### 2.2 毛玻璃（Glassmorphism / Liquid Glass）视觉规范
1. **材质层级**
   - **底部 Tab 栏与导航栏**：采用系统原生 `.ultraThinMaterial` / `.regularMaterial` 动态模糊，滚动书籍封面时透出柔和色彩。
   - **阅读页呼出菜单（HUD）**：点击屏幕中央呼出的顶部导航栏、底部工具栏、排版面板与听书控制条，全部采用悬浮圆角毛玻璃卡片设计，配合微弱内描边（`0.5pt` 半透明白/黑边框）增强层次感。
2. **动态沉浸感**
   - 听书模式下提取当前书籍封面的主色调生成动态高斯模糊背景，前景播放控件采用半透明毛玻璃浮层。
3. **无障碍与可读性**
   - 遵循 Apple HIG 规范，自动响应系统「降低透明度（Reduce Transparency）」设置，在浅色/深色模式下自动切换毛玻璃暗度与文字对比度。

---

## 3. 核心功能需求

### 3.1 书架管理与 EPUB 导入
1. **多渠道导入**
   - 支持通过系统「文件（Files）」App 批量导入无 DRM 的 EPUB 2 / EPUB 3 格式图书（后续扩展 TXT）。
   - 注册系统文件类型关联（`public.epub` / `.epub`），支持从微信、Safari、隔空投送中「用 Scrolla 打开」直接导入。
   - （V1.2）支持 Wi-Fi 局域网传书（内置轻量级本地 HTTP 服务，电脑浏览器扫码/输 IP 拖拽上传）。
2. **EPUB 深度解析**
   - 解析 `META-INF/container.xml` 定位 OPF（Package Document），提取元数据：书名、作者、简介、语言、封面（兼容 JPG/PNG/SVG；缺失封面时自动生成极简排版默认封面）。
   - 完整解析多级目录（兼容 EPUB 2 `toc.ncx` 与 EPUB 3 `nav.xhtml` 导航文档），支持目录层级折叠与展开，并持久化记住折叠状态。
3. **双模式阅读切换（核心特色）**
   - **纯文本重排模式**：提取 EPUB 书脊（Spine）XHTML 正文并按段落清洗结构，交由原生 TextKit 2 引擎重新排版，摆脱原书混乱 CSS，完美支持自定义字体、行距、主题与听书逐段高亮，适合长篇网文阅读。
   - **原书排版模式**（V1.1）：基于 `WKWebView`（或 Readium Swift Toolkit）加载本地解压后的 XHTML 与 CSS 样式、插图与表格，完整保留出版物精排效果。
4. **书架视图与管理**
   - 支持**网格（封面墙）**与**列表（带阅读进度条）**两种视图切换。
   - 支持自定义书籍分组、置顶、按「最近阅读 / 导入时间 / 书名」排序，以及书架内全局搜索（按书名/作者过滤）。

### 3.2 沉浸式阅读体验
1. **翻页与手势**
   - 支持**仿真翻页**、**覆盖滑动**、**平滑滚动（上下连续滚动）**、**无动画** 4 种翻页模式。
   - 支持点击区域自定义（左/中/右三区、单手模式）、实体音量键翻页（V1.1，音量减向后翻、音量加向前翻）。
2. **精细化排版设置**
   - **字体**：内置系统宋体 / 黑体 / 楷体（PingFang SC / Songti SC / Kaiti SC），支持从「文件」App 导入外部 `.ttf` / `.otf` 自定义字体（V1.1）。
   - **版式**：字号、行间距、段间距、首行缩进（默认 2 字符）、左右/上下页边距独立调节。
   - **主题**：内置**护眼纸质（Paper）**、**羊皮纸（Sepia）**、**浅绿护眼（Sage）**、**夜间纯黑（OLED Dark）**等预设主题，支持「跟随系统日夜模式自动切换」。
3. **阅读辅助**
   - 目录快速跳转、底部进度条拖动预览（显示章节与百分比）、书签添加与管理。
   - （V1.1）正文长按划线 / 笔记 / 查词（调用系统 `UIReferenceLibraryViewController` 词典）；正文内嵌插图点击全屏放大预览。

### 3.3 微软 Azure AI TTS 语音朗读
1. **配置与鉴权**
   - 提供「TTS 引擎配置」页面，支持用户输入 Azure Speech Key 与 Region（如 `eastasia`、`eastus`、`southeastasia` 等），Key 安全存储于 iOS Keychain。
   - 提供「一键测试连接」按钮，验证 Key 与 Region 有效性并反馈延迟。
   - 直接通过 REST API 请求 `https://<region>.tts.speech.microsoft.com/cognitiveservices/v1`（输出格式 `audio-24khz-48kbitrate-mono-mp3`），轻量化接入，零第三方重型 SDK 体积开销。
2. **音色与 SSML 精细控制**
   - 内置热门微软中文神经网络音色（如 `zh-CN-XiaoxiaoNeural` 晓晓、`zh-CN-YunxiNeural` 云希、`zh-CN-YunjianNeural` 云健、`zh-CN-XiaoyiNeural` 晓伊等），并支持在线拉取区域可用音色列表。
   - 通过 SSML 动态调节：语速（`0.5x - 2.0x`）、音调（Pitch）以及情感风格（Style，如旁白 `narration-relaxed`、聊天 `chat`、抒情 `affectionate`、严肃 `serious` 等）。
3. **听书交互与系统集成**
   - **逐段高亮与跟随**：朗读时正文自动高亮当前段落并平滑滚动/翻页到可见区域；点击任意段落可从该处直接开始朗读。
   - **后台与锁屏控制**：配置 `AVAudioSession`（`.playback` 模式）支持熄屏后台连续朗读；接入 `MPNowPlayingInfoCenter` 与 `MPRemoteCommandCenter`，支持锁屏界面、灵动岛、控制中心及 AirPods 控制播放/暂停、上一章/下一章。
   - **定时关闭**：支持 15 / 30 / 60 分钟或「读完本章后自动停止」。
4. **成本与流畅度优化（关键）**
   - **智能预加载（Prefetch）**：当前正在播放第 $N$ 段时，后台异步请求第 $N+1$ 和 $N+2$ 段的音频流，消除段落间停顿感。
   - **本地音频缓存**：将已合成的音频片段按 `书籍 ID + 章节索引 + 段落内容 SHA256 哈希` 缓存在本地磁盘（支持设置缓存上限如 500MB、LRU 自动淘汰及一键清理），重复听书或回退时零延迟、零额度消耗。
   - **断网/异常降级**：当网络异常或 Azure 额度耗尽（401/403/429）时，弹窗提示并支持一键无缝切换回 iOS 系统自带的 `AVSpeechSynthesizer` 离线语音。

### 3.4 数据同步与备份（V1.2）
- **iCloud 同步（可选）**：基于 CloudKit 同步书架进度、书签与阅读偏好设置（大体积 EPUB 文件可选是否上传至 iCloud Drive）。
- **WebDAV 备份**：参考 `legado-ios`，支持配置 WebDAV 服务器手动/自动备份与恢复阅读进度与设置。

---

## 4. 非功能性需求与性能指标

| 维度 | 具体指标与要求 |
| :--- | :--- |
| **启动与加载** | 冷启动时间 < 1 秒；10MB 以内的 EPUB 首次解析入库 ≤ 2 秒，二次打开秒开。 |
| **内存控制** | 采用按章/按需分页渲染机制，阅读百万字长篇小说时内存占用稳定在 150MB 以内。 |
| **安全隐私** | 纯本地化架构，不收集用户阅读记录；Azure Key 仅存于本地 Keychain，直接与微软官方服务器通信，不经过任何第三方中转。 |

---

## 5. 版本迭代路线图

| 阶段 | 核心交付目标 |
| :--- | :--- |
| **MVP (V1.0)** | 纯原生毛玻璃框架、EPUB 导入与深层解析（ZIP 解压 + OPF + NCX/Nav）、纯文本重排阅读引擎（4 种翻页模式 + 精细排版 + 多主题）、书架管理（网格/列表/分组/搜索）、微软 Azure REST API 听书（SSML 控制 + 预加载 + 磁盘缓存 + 后台锁屏控制 + 离线降级）。 |
| **V1.1** | 接入 EPUB 原书排版双模式（WKWebView）、自定义 `.ttf`/`.otf` 字体导入、实体音量键翻页、多级目录折叠记忆、长按划线笔记与系统词典、正文插图全屏预览。 |
| **V1.2** | iCloud / WebDAV 进度同步、Wi-Fi 局域网传书、灵动岛听书实时活动（Live Activities）、iPad 分屏与横屏双页排版适配。 |
