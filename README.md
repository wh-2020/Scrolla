<div align="center">

# Scrolla

**一款原生 SwiftUI + UIKit 打造的现代化 iOS 电子书阅读与 AI 有声听书应用**

[简体中文](README.md) · [日本語](README.ja.md) · [한국어](README.ko.md)

</div>

---

## 目录

- [项目简介](#项目简介)
- [核心功能](#核心功能)
- [核心优势](#核心优势)
- [技术栈与项目结构](#技术栈与项目结构)
- [环境要求与部署指南](#环境要求与部署指南)
- [可选服务配置](#可选服务配置)
- [开源协议与免责声明](#开源协议与免责声明)

---

## 项目简介

**Scrolla** 是一款面向 iOS 平台、遵循 Apple 原生设计语言的沉浸式阅读与听书应用。它既支持本地 **EPUB / TXT** 电子书导入排版阅读，也内置了兼容 **Legado（阅读）** 书源与书单格式的网络检索与章节缓存引擎，并提供多引擎 TTS 听书、多角色对话配音、广告文本净化与 WebDAV 云同步能力。

> **安全说明**：本开源仓库不包含任何内置的私人 API Key、自建 TTS 服务端地址或个人凭据，所有敏感配置均由用户自行部署并在应用内保存至系统 Keychain。

---

## 核心功能

### 1. 本地与在线书源阅读
- **本地书籍导入**：支持导入 `.epub` 与 `.txt` 文件，自动解析章节目录、封面与正文章节。
- **Legado 书源与书单兼容**：支持通过 JSON / URL 导入 Legado 书源与书单，内置搜索结果去重聚合、作者检索与相似度排序。
- **章节排版与缓存**：自动对采集章节进行段落排版规整、目录逆序智能修正（支持中英文数字章节号），支持当前章节预缓存及全本缓存到本地，减少重复网络拉取。
- **原生流畅阅读器**：基于 UIKit `UITableView` 混合封装的 `ReflowReaderView`，支持平滑滚动、章节跳转置顶定位、左侧滑出式目录抽屉、书签、划线高亮与阅读进度持久化。

### 2. 多引擎 TTS 听书与多角色配音
- **五大语音引擎**：
  - **Edge TTS（自建服务）**：对接自建 `edgeTTS` HTTP 服务，支持标准/高品质音质切换、健康检查（`/api/health`）与在线音色拉取（`/api/voices`）。
  - **Edge TTS（免费直连）**：内置微软 Edge 在线语音 WebSocket 客户端。
  - **Azure AI 语音**：支持微软 Azure Speech REST API，支持语音风格与自定义区域配置。
  - **自定义 HTTP TTS**：支持导入或手动配置 Legado 兼容的自定义 HTTP TTS 规则（`GET`/`POST` 模板占位符解析）。
  - **系统离线语音**：基于 `AVSpeechSynthesizer` 的本地离线兜底引擎。
- **多角色对话配音**：支持本地上下文规则 + 可选大模型（OpenAI 兼容接口）识别旁白、男声、女声及其他角色，并分别为不同角色分配音色。
- **锁屏与后台播控**：完整接入 `MPNowPlayingInfoCenter` 与 `MPRemoteCommandCenter`，支持锁屏封面、章节进度显示及耳机/线控播放控制。
- **播放体验优化**：
  - 播放页支持多段落歌词式上下文跟随与点击任意段落跳播；
  - 支持定速播放（0.8x - 2.0x）、自定义定时关闭（按分钟 / 读完本章）；
  - 音频缓存按书籍分类管理与空间上限控制。

### 3. 内容净化与 AI 过滤
- **正则 / 关键字替换规则**：支持按全局或指定书名配置广告文本屏蔽与替换规则，规则同时作用于阅读页面展示与 TTS 语音朗读。
- **AI 智能净化**：支持接入 OpenAI 兼容接口，辅助识别并过滤章节中的广告文本。

### 4. WebDAV 云备份与同步
- 支持标准 WebDAV 协议（如坚果云、Alist、Nextcloud、NAS 等），支持连接校验、手动备份/恢复以及退出阅读时自动云备份。
- 备份内容包含：书籍阅读与听书断点进度、书签、高亮笔记、书源、净化规则与书单（JSON 格式存储于云端 `Scrolla/` 目录，不含本地电子书原文件）。

### 5. 阅读统计与书架管理
- 支持书架搜索、分组筛选、置顶、封面展示、在线书籍更新检测与最近阅读续读/续听。
- 内置阅读时长与偏好统计视图。

---

## 核心优势

1. **原生性能与低功耗**：使用 SwiftUI + UIKit 混合架构与 SwiftData 本地持久化，长章节滚动流畅，退出阅读自动关闭非必要状态轮询，兼顾续航与内存占用。
2. **TTS 防限流与高可用**：
   - 首播采用「小批次（约 65 字）秒开」，后续自动合批（约 240 字）减少 5~8 倍请求频次；
   - 串行预加载 + `AVAudioPlayer` 预解码，实现段间与跨章无缝衔接；
   - 合成前自动清洗冗余引号与装饰符号，保留句读停顿标点，减轻服务端合成负担；
   - 支持后台切换保活（`beginBackgroundTask`）、通话/语音打断自动恢复以及在线引擎异常时的自动降级兜底。
3. **隐私与凭据安全**：所有 TTS API Key、AI 接口密钥及 WebDAV 密码均存储于 iOS 系统 **Keychain**（`Security.framework`），不写入明文配置文件。
4. **纯原生无重型第三方依赖**：核心功能均基于 Apple 系统框架实现，无需维护复杂的 CocoaPods / Carthage 依赖树，开箱即编译。

---

## 技术栈与项目结构

### 技术栈
| 类别 | 技术 / 框架 |
| :--- | :--- |
| 开发语言 | Swift 6.0（严格并发检查） |
| UI 框架 | SwiftUI + UIKit（`UITableView` 阅读排版容器） |
| 本地持久化 | SwiftData（`@Model`）+ `UserDefaults` + 本地文件缓存 |
| 安全存储 | Security（iOS Keychain） |
| 音频与播控 | AVFoundation（`AVAudioPlayer` / `AVAudioSession` / `AVSpeechSynthesizer`）+ MediaPlayer（`MPNowPlayingInfoCenter` / `MPRemoteCommandCenter`） |
| 网络通信 | `URLSession`（REST API、WebSocket、WebDAV `PROPFIND`/`MKCOL`/`PUT`/`GET`） |
| 电子书解析 | 自研 EPUB（基于 ZIP 解析）与 TXT 智能分章解析引擎 |

### 目录结构
```text
Scrolla/
├── App/                  # 应用入口与根视图（ScrollaApp, ContentView）
├── Models/               # SwiftData 数据模型与设置（Book, EPUBModels, LegadoModels, ReaderSettings）
├── Services/             # 核心业务服务
│   ├── EdgeTTSService.swift         # 自建 Edge TTS / Edge 直连 / 自定义 HTTP TTS 客户端
│   ├── AzureTTSService.swift        # Azure Speech REST 合成服务
│   ├── TTSPlaybackManager.swift     # 听书调度、合批合成、预加载与后台音频会话管理
│   ├── TTSCacheService.swift        # 按书籍分类的音频磁盘缓存管理
│   ├── LegadoSourceEngine.swift     # 书源规则解析引擎
│   ├── OnlineBookService.swift      # 在线搜索、目录拉取与正文加载
│   ├── OnlineBookCacheService.swift # 在线章节本地缓存
│   ├── ContentFilterService.swift   # 广告规则净化、AI 过滤与多角色脚本分析
│   ├── WebDAVSyncService.swift      # WebDAV 云同步与断点备份/恢复
│   ├── KeychainService.swift        # 系统 Keychain 凭据管理
│   ├── EPUBParserService.swift      # EPUB 解析
│   └── TXTParserService.swift       # TXT 分章解析
└── Views/                # 书架、发现（书源/书单）、阅读器、听书播放器、统计与设置页面
ScrollaTests/             # 单元测试
```

---

## 环境要求与部署指南

### 环境要求
- **macOS**：支持对应版本 Xcode 的 macOS 系统
- **Xcode**：支持 iOS 27 SDK 与 Swift 6.0 的 Xcode（当前工程 `IPHONEOS_DEPLOYMENT_TARGET = 27.0`）
- **运行设备**：iOS 模拟器或真机（如需真机调试，需准备 Apple 开发者账号）

### 本地编译与运行步骤

1. **克隆仓库**
   ```bash
   git clone https://github.com/<your-username>/Scrolla.git
   cd Scrolla
   ```

2. **打开 Xcode 工程**
   ```bash
   open Scrolla.xcodeproj
   ```

3. **配置签名（真机调试需要）**
   - 在 Xcode 左侧导航选中 `Scrolla` 工程 -> `TARGETS` -> `Scrolla` -> `Signing & Capabilities`。
   - 勾选 `Automatically manage signing`，选择你的 `Team`，并修改 `Bundle Identifier`（如 `com.yourname.scrolla`）以避免冲突。

4. **选择目标设备并运行**
   - 在 Xcode 顶部选择目标模拟器或已连接的 iPhone，按下 `Cmd + R` 编译运行。

5. **命令行构建（可选）**
   ```bash
   xcodebuild -project Scrolla.xcodeproj \
     -scheme Scrolla \
     -destination 'platform=iOS Simulator,name=iPhone 16' \
     ARCHS=arm64 build
   ```

---

## 可选服务配置

所有云端与增强服务均为可选配置，用户可在 App 内 **「我的」** 页面按需填写：

### 1. 自建 Edge TTS 服务（推荐）
- 可使用开源项目 [DejavuMoe/edgeTTS](https://github.com/DejavuMoe/edgeTTS) 通过 Docker 部署在自己的服务器或宝塔面板中：
  ```bash
  docker run -d --name edge-tts \
    -p 39013:39013 \
    -e PORT=39013 \
    -e API_KEY=your_random_secret_key \
    ghcr.io/dejavumoe/edgetts:latest
  ```
- 部署后配合反向代理开启 HTTPS，在 App 内 **「我的」->「语音引擎与朗读」->「Edge TTS（自建服务）」** 中填入服务地址与 `API_KEY` 即可，支持一键健康检查与服务端音色拉取。

### 2. Azure AI 语音 / AI 净化
- **Azure 语音**：填入 Azure Speech 订阅密钥与区域（如 `eastasia`）。
- **AI 净化与多角色识别**：填入任意 OpenAI 兼容接口的 `Base URL`（如 `https://api.openai.com/v1` 或 DeepSeek 等兼容接口）、模型名称与 `API Key`。

### 3. WebDAV 云同步
- 在 **「我的」->「WebDAV 云同步」** 中填写 WebDAV 服务器地址（如 `https://dav.jianguoyun.com/dav/`）、账号及应用专用密码，点击验证连接后即可使用手动备份、恢复及退出自动备份。

---

## 开源协议与免责声明

- 本项目仅作为个人学习与阅读工具技术交流使用。
- 用户自行导入的本地电子书文件、第三方书源规则及其产生的内容由用户自行负责。
- 使用微软 Edge TTS、Azure Speech 或第三方大模型接口时，请遵守对应服务商的使用条款与配额规范。
