<div align="center">

# Scrolla

**SwiftUI + UIKit 기반의 네이티브 iOS 전자책 리더 및 AI 오디오북 앱**

[简体中文](README.md) · [日本語](README.ja.md) · [한국어](README.ko.md)

</div>

---

## 목차

- [프로젝트 소개](#프로젝트-소개)
- [주요 기능](#주요-기능)
- [핵심 장점](#핵심-장점)
- [기술 스택 및 프로젝트 구조](#기술-스택-및-프로젝트-구조)
- [환경 요구사항 및 배포 가이드](#환경-요구사항-및-배포-가이드)
- [선택 서비스 설정 안내](#선택-서비스-설정-안내)
- [면책 조항](#면책-조항)

---

## 프로젝트 소개

**Scrolla**는 Apple 네이티브 디자인 언어를 따르는 iOS용 몰입형 전자책 리더 및 TTS 오디오북 앱입니다. 로컬 **EPUB / TXT** 도서 가져오기와 리플로우 열람을 지원할 뿐만 아니라 **Legado(위에두)** 호환 북소스 및 북리스트 검색·캐시 엔진을 내장하고 있으며, 멀티 엔진 TTS 낭독, 다중 화자(멀티 롤) 음성 배정, 광고 문구 정화, WebDAV 클라우드 동기화 기능을 제공합니다.

> **보안 안내**: 이 오픈소스 저장소에는 개인 API Key, 기본 셀프호스트 TTS 서버 주소 등 어떠한 민감한 자격 증명도 포함되어 있지 않습니다. 모든 설정은 사용자가 직접 입력하며 iOS 시스템 Keychain에 안전하게 저장됩니다.

---

## 주요 기능

### 1. 로컬 및 온라인 북소스 리더
- **로컬 도서 가져오기**: `.epub` 및 `.txt` 파일을 가져와 목차, 표지, 챕터 본문을 자동으로 파싱합니다.
- **Legado 북소스 / 북리스트 호환**: JSON 또는 URL을 통해 북소스와 북리스트를 가져올 수 있으며, 검색 결과 중복 병합, 작가 검색, 유사도 정렬을 지원합니다.
- **본문 정돈 및 캐싱**: 수집된 챕터의 문단 줄바꿈 정돈, 역순 목차 자동 보정, 다음 챕터 선캐시 및 전권 로컬 캐시 다운로드를 지원합니다.
- **부드러운 네이티브 리더**: UIKit `UITableView` 기반의 `ReflowReaderView`를 통해 매끄러운 스크롤, 좌측 슬라이드 목차 서랍, 책갈피, 형광펜 메모 및 읽기 위치 자동 저장을 제공합니다.

### 2. 멀티 엔진 TTS 낭독 및 다중 화자 배정
- **5가지 음성 엔진 지원**:
  - **Edge TTS(셀프호스트)**: 자체 구축한 `edgeTTS` HTTP 서버와 연동하며, 표준/고음질 전환, 헬스 체크(`/api/health`), 서버 보이스 목록 불러오기(`/api/voices`)를 지원합니다.
  - **Edge TTS(직접 연결)**: Microsoft Edge 온라인 음성 WebSocket 클라이언트를 내장하고 있습니다.
  - **Azure AI Speech**: Azure Speech REST API, 리전 및 음성 스타일 설정을 지원합니다.
  - **사용자 지정 HTTP TTS**: Legado 호환 커스텀 HTTP TTS 규칙을 지원합니다.
  - **시스템 오프라인 음성**: `AVSpeechSynthesizer` 기반 로컬 오프라인 폴백 엔진을 제공합니다.
- **다중 화자(멀티 롤) 낭독**: 로컬 규칙 및 선택적 LLM(OpenAI 호환 API)을 통해 내레이션, 남성, 여성, 기타 화자를 구분하고 역할별로 서로 다른 음성을 지정할 수 있습니다.
- **잠금 화면 및 백그라운드 제어**: `MPNowPlayingInfoCenter` 및 `MPRemoteCommandCenter`와 완벽히 연동되어 잠금 화면 표지·진행률 표시 및 이어폰 제어를 지원합니다.
- **플레이어 편의 기능**: 가사 스타일 다중 문단 컨텍스트 표시 및 터치 이동, 배속(0.8x~2.0x) 즉시 반영, 취침 타이머(분 단위 / 현재 챕터 종료 후 정지), 도서별 오디오 캐시 용량 관리 기능을 제공합니다.

### 3. 광고 문구 정화 및 AI 필터링
- **정규식 / 키워드 치환 규칙**: 전역 또는 특정 도서별로 광고 문구 차단 규칙을 설정할 수 있으며, 화면 표시와 TTS 음성 낭독 모두에 동일하게 적용됩니다.
- **AI 스마트 정화**: OpenAI 호환 API를 연동하여 본문 내 광고성 문구를 자동으로 식별 및 제거합니다.

### 4. WebDAV 클라우드 백업 및 동기화
- 坚果云(Nutstore), Alist, Nextcloud, NAS 등 표준 WebDAV 서버를 지원하며 연결 테스트, 수동 백업/복원 및 읽기 종료 시 자동 클라우드 백업을 제공합니다.
- 백업 항목: 도서 읽기/듣기 진행 위치, 책갈피, 형광펜 메모, 북소스, 정화 규칙, 북리스트(클라우드 `Scrolla/` 폴더에 JSON으로 저장되며 로컬 전자책 원본 파일은 제외됩니다).

### 5. 독서 통계 및 책장 관리
- 책장 내 검색, 그룹 분류, 상단 고정, 온라인 도서 업데이트 확인 및 최근 기록 이어 읽기/듣기를 지원합니다.

---

## 핵심 장점

1. **네이티브 성능과 저전력 설계**: SwiftUI + UIKit 하이브리드 구조와 SwiftData 영속화를 통해 긴 챕터도 부드럽게 스크롤되며, 리더 종료 시 불필요한 상태 폴링을 중단해 배터리 소모를 줄입니다.
2. **TTS 호출 빈도 최적화 및 끊김 방지**:
   - 첫 재생 시 약 65자 단위의 빠른 소형 배치로 즉시 재생을 시작하고, 이후에는 약 240자 단위로 자동 병합하여 API 요청 횟수를 5~8배 줄입니다.
   - 순차 프리페치와 `AVAudioPlayer` 사전 디코딩으로 문단 및 챕터 간 끊김 없는 전환을 구현했습니다.
   - 음성 합성 전 불필요한 따옴표와 장식 기호를 정리하되 문장 부호의 호흡은 유지하여 서버 부하를 줄입니다.
   - 백그라운드 전환 시 작업 유지(`beginBackgroundTask`), 통화/음성 안내 인터럽션 자동 복구, 온라인 엔진 장애 시 자동 폴백을 지원합니다.
3. **강력한 자격 증명 보호**: 모든 TTS API Key, AI API Key, WebDAV 비밀번호는 iOS 시스템 **Keychain**(`Security.framework`)에 안전하게 저장됩니다.
4. **외부 패키지 의존성 최소화**: Apple 기본 프레임워크만으로 구성되어 별도의 패키지 관리자 설정 없이 Xcode에서 바로 빌드할 수 있습니다.

---

## 기술 스택 및 프로젝트 구조

### 기술 스택
| 구분 | 기술 / 프레임워크 |
| :--- | :--- |
| 언어 | Swift 6.0 (Strict Concurrency) |
| UI | SwiftUI + UIKit (`UITableView` 리플로우 컨테이너) |
| 로컬 저장소 | SwiftData (`@Model`), `UserDefaults`, 로컬 파일 캐시 |
| 보안 저장소 | Security (iOS Keychain) |
| 오디오 및 미디어 제어 | AVFoundation (`AVAudioPlayer` / `AVAudioSession` / `AVSpeechSynthesizer`), MediaPlayer |
| 네트워크 | `URLSession` (REST API, WebSocket, WebDAV `PROPFIND`/`MKCOL`/`PUT`/`GET`) |
| 전자책 파서 | 자체 EPUB(ZIP 기반) 및 TXT 챕터 분할 파서 |

### 디렉토리 구조
```text
Scrolla/
├── App/                  # 앱 진입점 및 루트 뷰 (ScrollaApp, ContentView)
├── Models/               # SwiftData 모델 및 설정 (Book, EPUBModels, LegadoModels, ReaderSettings)
├── Services/             # 핵심 서비스 (TTS, 북소스 엔진, 캐시, WebDAV, 파서, Keychain)
└── Views/                # 책장, 탐색(북소스/북리스트), 리더, TTS 플레이어, 통계, 설정 화면
ScrollaTests/             # 단위 테스트
```

---

## 환경 요구사항 및 배포 가이드

### 환경 요구사항
- **macOS**: 해당 Xcode 버전을 지원하는 macOS
- **Xcode**: iOS 27 SDK 및 Swift 6.0을 지원하는 Xcode (`IPHONEOS_DEPLOYMENT_TARGET = 27.0`)
- **실행 대상**: iOS 시뮬레이터 또는 실제 iPhone 기기

### 빌드 및 실행 방법

1. **저장소 복제**
   ```bash
   git clone https://github.com/<your-username>/Scrolla.git
   cd Scrolla
   ```

2. **Xcode 프로젝트 열기**
   ```bash
   open Scrolla.xcodeproj
   ```

3. **서명(Signing) 설정 (실제 기기 테스트 시)**
   - Xcode에서 `Scrolla` 타깃의 `Signing & Capabilities` 탭을 엽니다.
   - `Automatically manage signing`을 체크하고 본인의 `Team`을 선택한 뒤, `Bundle Identifier`를 고유한 값(예: `com.yourname.scrolla`)으로 변경합니다.

4. **빌드 및 실행**
   - 상단 기기 선택 메뉴에서 시뮬레이터 또는 연결된 iPhone을 고른 후 `Cmd + R`을 눌러 실행합니다.

5. **CLI 빌드 (선택 사항)**
   ```bash
   xcodebuild -project Scrolla.xcodeproj \
     -scheme Scrolla \
     -destination 'platform=iOS Simulator,name=iPhone 16' \
     ARCHS=arm64 build
   ```

---

## 선택 서비스 설정 안내

클라우드 및 AI 연동 기능은 모두 선택 사항이며, 앱 내 **「我的(설정)」** 화면에서 직접 구성할 수 있습니다:

### 1. 셀프호스트 Edge TTS 서버 (권장)
- 오픈소스 [DejavuMoe/edgeTTS](https://github.com/DejavuMoe/edgeTTS)를 Docker로 배포하고 리버스 프록시로 HTTPS를 적용합니다:
  ```bash
  docker run -d --name edge-tts \
    -p 39013:39013 \
    -e PORT=39013 \
    -e API_KEY=your_random_secret_key \
    ghcr.io/dejavumoe/edgetts:latest
  ```
- 앱 내 **「语音引擎与朗读」→「Edge TTS（自建服务）」**에 서버 주소와 `API_KEY`를 입력하면 상태 점검 및 서버 보이스 목록 조회가 가능합니다.

### 2. Azure AI Speech / AI 정화
- **Azure Speech**: 구독 키와 리전 이름을 입력합니다.
- **AI 정화 및 다중 화자 분석**: OpenAI 호환 API의 `Base URL`, 모델 이름, `API Key`를 입력합니다.

### 3. WebDAV 클라우드 동기화
- **「WebDAV 云同步」**에서 서버 주소(예: `https://dav.jianguoyun.com/dav/`), 계정, 앱 전용 비밀번호를 입력하고 연결을 확인한 뒤 백업 및 복원을 사용할 수 있습니다.

---

## 면책 조항

- 본 프로젝트는 개인 학습 및 기술 교류 목적으로 공개되었습니다.
- 사용자가 직접 추가한 로컬 전자책 파일 및 외부 북소스의 콘텐츠에 대한 책임은 사용자 본인에게 있습니다.
- 외부 TTS 및 AI API 사용 시 각 서비스 제공업체의 이용 약관과 할당량 정책을 준수하시기 바랍니다.
