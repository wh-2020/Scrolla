<div align="center">

# Scrolla

**멀티 엔진 TTS 오디오북 경험을 핵심으로 한 네이티브 SwiftUI + UIKit 기반 iOS 전자책 리더**

[English](README.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [한국어](README.ko.md)

</div>

---

## 목차

- [개요](#개요)
- [핵심 강점: 플래그십 TTS 오디오 경험](#핵심-강점-플래그십-tts-오디오-경험)
- [주요 기능](#주요-기능)
- [기술 스택 및 구조](#기술-스택-및-구조)
- [빌드 및 실행](#빌드-및-실행)
- [선택 서비스 설정](#선택-서비스-설정)
- [면책 조항](#면책-조항)

---

## 개요

**Scrolla**는 Apple 네이티브 디자인 언어를 따르는 iOS용 전자책 리더 및 TTS 오디오북 앱입니다. 로컬 **EPUB / TXT** 열람과 **Legado** 호환 북소스 검색·캐싱을 지원하며, 특히 장편 소설 청취에 최적화된 **멀티 엔진 TTS 낭독 시스템**이 가장 큰 강점입니다.

> **보안 안내**: 이 저장소에는 개인 API Key나 기본 서버 주소 등 민감한 정보가 포함되어 있지 않습니다. 모든 자격 증명은 사용자가 직접 입력하며 iOS **Keychain**에 안전하게 보관됩니다.

---

## 핵심 강점: 플래그십 TTS 오디오 경험

1. **5가지 TTS 엔진 및 자동 폴백**
   - **셀프호스트 Edge TTS** ([wh-2020/edgetts-pro](https://github.com/wh-2020/edgetts-pro)): 표준/고음질 전환, 헬스 체크(`/api/health`), 서버 보이스 목록 불러오기(`/api/voices`) 지원.
   - **Edge TTS(직접 연결)**: Microsoft Edge WebSocket 음성 합성 내장.
   - **Azure AI Speech**: 사용자 지정 Subscription Key 및 Region, 감정 스타일 설정 지원.
   - **커스텀 HTTP TTS**: Legado 호환 JSON 규칙 지원.
   - **시스템 오프라인 음성**: `AVSpeechSynthesizer` 기반 로컬 폴백.

2. **빠른 첫 재생 + 스마트 배치 병합 (요청 횟수 5~8배 감소)**
   - **콜드 스타트 빠른 재생**: 첫 재생 시 약 65자(1~2문단) 단위로 즉시 재생을 시작해 대기 시간을 최소화합니다.
   - **요청 빈도 최적화 배치**: 이후에는 같은 화자의 짧은 문단을 약 240자(최대 8문단)씩 자동 병합해 `429/502` 제한과 배터리 소모를 크게 줄입니다.
   - **실시간 문단 추적**: 병합된 오디오 재생 중에도 현재 읽는 문단 위치와 하이라이트를 실시간으로 동기화합니다.

3. **순차 프리페치 + 사전 디코딩으로 끊김 없는 전환**
   - 다음 배치(챕터 경계 포함)를 백그라운드에서 순차적으로 미리 받아 `AVAudioPlayer`를 사전 디코딩해 0ms 전환을 구현했습니다.

4. **TTS 합성용 문장 부호 정제**
   - 화면에 보이는 본문은 그대로 유지한 채, 음성 합성용 텍스트에서만 불필요한 따옴표와 장식 기호를 제거해 서버 부담을 줄입니다.

5. **다중 화자(멀티 롤) 배정 및 백그라운드 안정성**
   - 로컬 규칙 및 선택적 OpenAI 호환 LLM으로 내레이션/남성/여성/기타 역할을 구분합니다. `MPNowPlayingInfoCenter`, `beginBackgroundTask`, 인터럽션 자동 복구를 통해 잠금 화면에서도 안정적으로 재생됩니다.

---

## 주요 기능

- **로컬 및 온라인 독서**: `.epub`/`.txt` 파싱, Legado 북소스/북리스트, 역순 목차 자동 보정, 전권 로컬 캐시, UIKit `UITableView` 기반 부드러운 스크롤.
- **광고 문구 정화 및 AI 필터링**: 화면 표시와 TTS 낭독 모두에 동일한 치환 규칙 적용.
- **WebDAV 클라우드 동기화**: 읽기/듣기 위치, 책갈피, 메모, 북소스, 규칙, 북리스트를 `Scrolla/` 폴더에 JSON으로 백업(종료 시 자동 백업 지원).

---

## 기술 스택 및 구조

| 구분 | 기술 / 프레임워크 |
| :--- | :--- |
| 언어 | Swift 6.0 (Strict Concurrency) |
| UI | SwiftUI + UIKit (`UITableView`) |
| 저장소 | SwiftData (`@Model`), `UserDefaults`, 로컬 파일 캐시 |
| 보안 | `Security.framework` (iOS Keychain) |
| 오디오/미디어 | `AVFoundation`, `MediaPlayer` |
| 네트워크 | `URLSession` (REST, WebSocket, WebDAV) |

---

## 빌드 및 실행

- **macOS** 및 iOS 27 SDK / Swift 6.0 지원 **Xcode** (`IPHONEOS_DEPLOYMENT_TARGET = 27.0`)
- `git clone https://github.com/wh-2020/Scrolla.git` 후 `Scrolla.xcodeproj`를 열어 `Cmd + R`로 실행할 수 있습니다.

---

## 선택 서비스 설정

1. **셀프호스트 Edge TTS**: [https://github.com/wh-2020/edgetts-pro](https://github.com/wh-2020/edgetts-pro) 배포 후 설정 화면에 URL과 API Key를 입력합니다.
2. **Azure AI Speech / AI 필터**: 본인의 Azure Key/Region 또는 OpenAI 호환 API 정보를 입력합니다.
3. **WebDAV**: WebDAV 서버 주소, 계정, 앱 전용 비밀번호를 입력합니다.

---

## 면책 조항

- 본 프로젝트는 개인 학습 및 기술 공유 목적으로 공개되었습니다. 도서 파일, 외부 북소스 및 API 사용에 대한 책임은 사용자 본인에게 있습니다.
