<div align="center">

# Scrolla

**A Native SwiftUI + UIKit iOS eBook Reader & AI Audiobook App Powered by Multi-Engine TTS**

[English](README.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [한국어](README.ko.md)

</div>

---

## Table of Contents

- [Overview](#overview)
- [Core Advantage: Flagship TTS Audio Experience](#core-advantage-flagship-tts-audio-experience)
- [Key Features](#key-features)
- [Tech Stack & Project Structure](#tech-stack--project-structure)
- [Requirements & Deployment](#requirements--deployment)
- [Optional Service Configuration](#optional-service-configuration)
- [License & Disclaimer](#license--disclaimer)

---

## Overview

**Scrolla** is a native iOS eBook reader and audiobook player designed around Apple's native Human Interface Guidelines. It supports local **EPUB / TXT** import and reflow reading, **Legado-compatible** online book sources and book lists, and a deeply optimized **multi-engine Text-to-Speech (TTS)** pipeline with multi-role voice acting, ad-text purification, and WebDAV cloud sync.

> **Security Notice**: This open-source repository contains **zero hardcoded API keys, private server URLs, or personal credentials**. All TTS keys (Edge TTS, Azure Speech), AI API keys, and WebDAV passwords are entered by the user and stored securely in the iOS **Keychain**.

---

## Core Advantage: Flagship TTS Audio Experience

Scrolla's biggest strength is its **low-latency, rate-limit-resistant, gapless TTS audio engine** built specifically for long-form novel listening:

1. **5 Flexible TTS Engines + Automatic Fallback**
   - **Self-Hosted Edge TTS** ([wh-2020/edgetts-pro](https://github.com/wh-2020/edgetts-pro)): Supports standard/high quality switching, health checks (`/api/health`), and dynamic server voice fetching (`/api/voices`).
   - **Edge TTS (Direct)**: Built-in Microsoft Edge WebSocket speech synthesis client.
   - **Azure AI Speech**: Custom subscription key & region configuration with voice style support.
   - **Custom HTTP TTS**: Compatible with Legado-format JSON HTTP TTS rules (`{{speakText}}`, `{{speakSpeed}}`, `{{speakVoice}}`).
   - **System Offline TTS**: `AVSpeechSynthesizer` local fallback when offline or when online engines fail.

2. **Fast-Start + Smart Batching (5x–8x Fewer Requests)**
   - **Cold-Start Fast Burst**: The very first batch uses a small ~65-character window (1–2 paragraphs) so playback starts almost immediately.
   - **Anti-Rate-Limit Batching**: Subsequent batches automatically merge consecutive same-voice short paragraphs into ~240-character chunks (up to 8 paragraphs), drastically reducing HTTP requests, avoiding `429/502` throttling, and cutting battery/network overhead.
   - **Real-Time Paragraph Tracking**: Automatically tracks the active paragraph inside a merged audio batch and keeps the reader highlight and progress synced.

3. **Zero-Gap Serial Prefetch & Pre-Decoding**
   - Prefetches upcoming batched segments (including cross-chapter preloading) sequentially in the background and pre-decodes `AVAudioPlayer` instances for 0ms transitions.

4. **TTS Text Sanitization**
   - Strips redundant quotation marks, brackets, decorative symbols, and zero-width characters before synthesis while preserving natural pause punctuation—keeping visible reader text untouched.

5. **Multi-Role Dialogue Voice Acting**
   - Combines local dialogue heuristics with optional OpenAI-compatible LLM analysis to assign distinct voices for Narration, Male, Female, and Other characters.

6. **Rock-Solid Background & Lock Screen Playback**
   - Integrates `MPNowPlayingInfoCenter` and `MPRemoteCommandCenter` (artwork, chapter progress, lock-screen & headphone controls), uses `beginBackgroundTask` during network transitions, and retries `AVAudioSession` activation after phone/Siri/voice interruptions.

---

## Key Features

### 1. Local & Online Book Reading
- **Local Import**: Parses `.epub` and `.txt` files with automatic TOC, cover, and chapter extraction.
- **Legado Source & Book List Support**: Import via JSON or URL, with deduplicated multi-source search, author search, similarity ranking, and one-tap source switching.
- **Chapter Formatting & Caching**: Normalizes messy scraped paragraphs, fixes reversed TOCs, and supports pre-caching upcoming chapters or caching the entire book locally.
- **Smooth Hybrid Reader**: `UITableView`-backed `ReflowReaderView` with left slide-out TOC drawer, bookmarks, highlights, and persistent reading position.

### 2. Ad Filtering & AI Content Purification
- **Regex / Keyword Rules**: Global or per-book replacement rules applied uniformly to **both** reader display and TTS audio playback.
- **AI Ad Filtering**: Optional OpenAI-compatible endpoint to detect and strip embedded ad paragraphs.

### 3. WebDAV Cloud Backup & Sync
- Compatible with standard WebDAV servers (Nutstore/坚果云, Alist, Nextcloud, NAS, etc.) with auto-backup on exiting the reader.
- Backs up reading/TTS progress, bookmarks, highlights, book sources, replace rules, and book lists as JSON in `Scrolla/`.

### 4. Bookshelf & Reading Statistics
- Bookshelf search, grouping, pinning, update checks, and reading duration/habit analytics.

---

## Tech Stack & Project Structure

| Category | Technology / Framework |
| :--- | :--- |
| Language | Swift 6.0 (Strict Concurrency) |
| UI | SwiftUI + UIKit (`UITableView` reflow reader) |
| Persistence | SwiftData (`@Model`), `UserDefaults`, local file cache |
| Security | `Security.framework` (iOS Keychain) |
| Audio & Media | `AVFoundation` (`AVAudioPlayer`, `AVAudioSession`, `AVSpeechSynthesizer`), `MediaPlayer` |
| Networking | `URLSession` (REST API, WebSocket, WebDAV `PROPFIND`/`MKCOL`/`PUT`/`GET`) |
| Parsers | Built-in EPUB (ZIP archive) & TXT chapter parsers |

```text
Scrolla/
├── App/                  # App entry point & root container (ScrollaApp, ContentView)
├── Models/               # SwiftData models & settings (Book, EPUBModels, LegadoModels, ReaderSettings)
├── Services/             # TTS engines, playback manager, cache, Legado engine, WebDAV, Keychain, parsers
└── Views/                # Bookshelf, Discover, Reader, TTS Player Overlay, Stats, Settings
ScrollaTests/             # Unit tests
.github/workflows/        # GitHub Actions unsigned IPA release workflow
```

---

## Requirements & Deployment

### Requirements
- **macOS** with Xcode supporting iOS 27 SDK & Swift 6.0 (`IPHONEOS_DEPLOYMENT_TARGET = 27.0`)
- **iOS Simulator** or physical iPhone (requires Apple Developer account for device signing)

### Build & Run Locally
1. **Clone the repository**
   ```bash
   git clone https://github.com/wh-2020/Scrolla.git
   cd Scrolla
   ```
2. **Open in Xcode**
   ```bash
   open Scrolla.xcodeproj
   ```
3. **Configure Signing (for physical devices)**
   - Select `Scrolla` target -> `Signing & Capabilities` -> enable `Automatically manage signing`, choose your `Team`, and customize the `Bundle Identifier`.
4. **Run**
   - Select a simulator or connected iPhone and press `Cmd + R`.

---

## Optional Service Configuration

### 1. Self-Hosted Edge TTS (`wh-2020/edgetts-pro`)
Deploy [https://github.com/wh-2020/edgetts-pro](https://github.com/wh-2020/edgetts-pro) on your own server (e.g., via Docker + HTTPS reverse proxy), then enter your server URL and optional API Key in **Settings -> Voice Engine & Reading -> Edge TTS (Self-Hosted)**.

### 2. Azure AI Speech & AI Filtering
- **Azure Speech**: Enter your own Azure Region (e.g., `eastasia`) and Subscription Key in **Settings -> Voice Engine & Reading**.
- **AI Purification / Multi-Role**: Enter any OpenAI-compatible `Base URL`, model name, and `API Key`.

### 3. WebDAV Sync
- Configure your WebDAV server URL, username, and app password in **Settings -> WebDAV Cloud Sync**.

---

## License & Disclaimer

- This project is open-sourced for personal learning and technical exchange.
- Users are solely responsible for any local eBooks, third-party book sources, and external TTS/AI API usage terms.
