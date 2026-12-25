<div align="center">

# Scrolla

**一款原生 SwiftUI + UIKit 打造的现代化 iOS 电子书阅读与多引擎 TTS 有声听书应用**

[English](README.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [한국어](README.ko.md)

</div>

---

## 目录

- [项目简介](#项目简介)
- [核心优势：旗舰级 TTS 听书体验](#核心优势旗舰级-tts-听书体验)
- [核心功能](#核心功能)
- [技术栈与项目结构](#技术栈与项目结构)
- [环境要求与部署指南](#环境要求与部署指南)
- [可选服务配置](#可选服务配置)
- [免责声明](#免责声明)

---

## 项目简介

**Scrolla** 是一款面向 iOS 平台、遵循 Apple 原生设计语言的沉浸式阅读与听书应用。支持本地 **EPUB / TXT** 电子书导入排版，内置兼容 **Legado（阅读）** 书源与书单的网络检索和章节缓存引擎，并以深度打磨的**多引擎 TTS 听书系统**为核心，提供多角色对话配音、广告文本净化与 WebDAV 云同步能力。

> **安全说明**：本开源仓库**不包含任何硬编码的私人 API Key、默认服务端地址或个人凭据**。所有语音、AI 与 WebDAV 凭据均由用户自行配置，并安全保存至系统 **Keychain**。

---

## 核心优势：旗舰级 TTS 听书体验

Scrolla 最核心的竞争力在于专为长篇小说听书场景深度优化的 **低延迟、防限流、无缝衔接 TTS 引擎**：

1. **五大语音引擎 + 自动容灾降级**
   - **Edge TTS（自建服务）**：完美对接开源项目 [wh-2020/edgetts-pro](https://github.com/wh-2020/edgetts-pro)，支持标准/高品质音质切换、健康检查（`/api/health`）与服务端音色动态拉取（`/api/voices`）。
   - **Edge TTS（免费直连）**：内置微软 Edge 在线语音 WebSocket 合成客户端。
   - **Azure AI 语音**：支持用户自定义填写 Azure Speech 区域与订阅密钥，支持情感风格选择。
   - **自定义 HTTP TTS**：兼容 Legado 格式自定义 HTTP TTS 规则（`{{speakText}}`、`{{speakSpeed}}`、`{{speakVoice}}`）。
   - **系统离线语音**：基于 `AVSpeechSynthesizer` 的本地离线兜底引擎。

2. **首播秒开 + 智能合批防限流（请求量降低 5~8 倍）**
   - **冷启动小批次秒开**：首次起播、切章或跳转时采用约 65 字（1~2 段）的小批次，显著缩短首音等待时间。
   - **后续大合批降频**：后续自动将连续相同音色的短段落合并为约 240 字（最多 8 段）发送一次请求，大幅降低请求频次、避免触发 `429/502` 限流并降低耗电。
   - **批次内段落实时追踪**：播放合批音频时按字数比例实时追踪当前朗读段落，同步高亮与阅读进度。

3. **串行预加载 + 预解码，段间/跨章 0ms 衔接**
   - 后台单任务串行预加载后续批次（含跨章预加载），并提前解码准备 `AVAudioPlayer`，避免并发打满服务端的同时实现无缝衔接。

4. **TTS 合成前标点清洗减负**
   - 合成前自动过滤冗余引号、成对括号、装饰符号与零宽字符，保留控制语调停顿的句读标点，减轻服务端负担（不影响阅读界面正文显示）。

5. **多角色对话配音**
   - 支持本地上下文规则 + 可选 OpenAI 兼容大模型接口，自动识别旁白、男声、女声及其他角色并分配不同音色。

6. **锁屏播控与后台高可用**
   - 完整接入 `MPNowPlayingInfoCenter` 与 `MPRemoteCommandCenter`（锁屏封面、章节进度、耳机控制），在网络切换间隙申请 `beginBackgroundTask` 保活，并在通话/语音打断后自动重激活 `AVAudioSession` 续播。

---

## 核心功能

### 1. 本地与在线书源阅读
- **本地导入**：支持 `.epub` 与 `.txt` 文件自动解析目录、封面与章节。
- **Legado 书源与书单**：支持 JSON / URL 导入，支持多源搜索去重聚合、作者检索、相似度排序与一键换源。
- **排版与缓存**：自动对采集正文进行段落规整、逆序目录智能修正，支持后续章节预缓存及全本缓存到本地。
- **混合架构阅读器**：基于 UIKit `UITableView` 的 `ReflowReaderView`，支持平滑滚动、左侧滑出式目录抽屉、书签、划线高亮与断点记录。

### 2. 内容净化与 AI 过滤
- **正则 / 关键字规则**：支持全局或指定书名屏蔽广告文本，**阅读显示与 TTS 听书同步生效**。
- **AI 智能净化**：可接入 OpenAI 兼容接口辅助识别广告段落。

### 3. WebDAV 云同步与自动备份
- 支持坚果云、Alist、Nextcloud、NAS 等标准 WebDAV 服务，支持退出阅读时自动云备份阅读/听书进度、书签、笔记、书源、净化规则与书单（JSON 存储于 `Scrolla/` 目录）。

### 4. 书架管理与阅读统计
- 书架搜索、分组筛选、置顶、更新提醒与阅读时长统计。

---

## 技术栈与项目结构

| 类别 | 技术 / 框架 |
| :--- | :--- |
| 开发语言 | Swift 6.0（严格并发检查） |
| UI 框架 | SwiftUI + UIKit（`UITableView` 阅读排版容器） |
| 本地持久化 | SwiftData（`@Model`）、`UserDefaults`、本地文件缓存 |
| 安全存储 | `Security.framework`（iOS Keychain） |
| 音频与播控 | `AVFoundation`、`MediaPlayer` |
| 网络通信 | `URLSession`（REST API、WebSocket、WebDAV） |
| 电子书解析 | 自研 EPUB（ZIP 解析）与 TXT 分章解析引擎 |

```text
Scrolla/
├── App/                  # 应用入口与根视图
├── Models/               # SwiftData 模型与设置
├── Services/             # TTS 引擎、播放调度、缓存、书源引擎、WebDAV、Keychain 与解析服务
└── Views/                # 书架、发现、阅读器、听书播放器、统计与设置页面
ScrollaTests/             # 单元测试
.github/workflows/        # GitHub Actions 自动构建未签名 IPA 工作流
```

---

## 环境要求与部署指南

### 环境要求
- **macOS** 与支持 iOS 27 SDK / Swift 6.0 的 **Xcode**（`IPHONEOS_DEPLOYMENT_TARGET = 27.0`）
- **iOS 模拟器**或真机（真机运行需配置 Apple 开发者签名）

### 本地编译运行
1. **克隆仓库**
   ```bash
   git clone https://github.com/wh-2020/Scrolla.git
   cd Scrolla
   ```
2. **打开工程并运行**
   ```bash
   open Scrolla.xcodeproj
   ```
   真机调试请在 `Signing & Capabilities` 中选择你的 `Team` 并修改 `Bundle Identifier`，随后 `Cmd + R` 运行。

---

## 可选服务配置

1. **自建 Edge TTS 服务（推荐）**：按 [https://github.com/wh-2020/edgetts-pro](https://github.com/wh-2020/edgetts-pro) 部署服务端后，在 **「我的」->「语音引擎与朗读」->「Edge TTS（自建服务）」** 填入服务地址与 API Key。
2. **Azure AI 语音 / AI 净化**：在设置页填入自己的 Azure Region / Subscription Key 或 OpenAI 兼容接口信息，均保存于 Keychain。
3. **WebDAV 云同步**：在 **「我的」->「WebDAV 云同步」** 填入服务器地址、账号与应用专用密码。

---

## 免责声明

- 本项目仅用于个人学习与技术交流；用户自行导入的书籍、书源及第三方 API 使用均需自行遵守相关条款与法规。
