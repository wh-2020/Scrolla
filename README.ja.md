<div align="center">

# Scrolla

**SwiftUI + UIKit で構築されたネイティブ iOS 電子書籍リーダー＆AI オーディオブックアプリ**

[简体中文](README.md) · [日本語](README.ja.md) · [한국어](README.ko.md)

</div>

---

## 目次

- [概要](#概要)
- [主な機能](#主な機能)
- [主な特長・強み](#主な特長強み)
- [技術スタックとディレクトリ構成](#技術スタックとディレクトリ構成)
- [動作環境とビルド・デプロイ手順](#動作環境とビルドデプロイ手順)
- [外部サービス設定ガイド](#外部サービス設定ガイド)
- [免責事項](#免責事項)

---

## 概要

**Scrolla** は、Apple のネイティブデザイン言語に準拠した iOS 向けの没入型リーダー＆音声朗読（TTS）アプリです。ローカルの **EPUB / TXT** 電子書籍のインポート・組版表示に加え、**Legado（閲読）** 互換のブックソース／ブックリスト検索・キャッシュエンジンを内蔵し、マルチエンジン TTS 朗読、AI／ローカルによるマルチロール（複数話者）読み上げ、広告テキスト除去、WebDAV クラウド同期機能を備えています。

> **セキュリティについて**：本リポジトリには開発者個人の API キー、セルフホスト TTS サーバー URL、認証情報などのデフォルト設定は含まれていません。すべての機密設定はユーザー自身の環境で用意し、アプリ内の iOS Keychain に安全に保存されます。

---

## 主な機能

### 1. ローカル＆オンライン書籍リーダー
- **ローカル書籍インポート**：`.epub` / `.txt` ファイルを読み込み、目次・表紙・本文チャプターを自動解析。
- **Legado ソース／ブックリスト互換**：JSON または URL からブックソース・ブックリストを取り込み可能。検索結果の重複統合、著者名検索、類似度ランキングに対応。
- **組版整形とスマートキャッシュ**：取得した章の段落整形、逆順目次の自動補正、先読みキャッシュおよび全章一括ローカルキャッシュに対応。
- **ネイティブ高速リーダー**：UIKit `UITableView` ベースの `ReflowReaderView` により滑らかなスクロールを実現。左スワイプ／ボタンで開く目次ドロワー、しおり、ハイライト・メモ、読書位置の自動保存に対応。

### 2. マルチエンジン TTS 朗読＆複数話者機能
- **5種類の音声エンジンに対応**：
  - **Edge TTS（セルフホスト）**：自作の `edgeTTS` HTTP サーバーに接続。標準／高品質音質の切替、ヘルスチェック（`/api/health`）、ボイス一覧取得（`/api/voices`）に対応。
  - **Edge TTS（直接接続）**：Microsoft Edge オンライン音声の WebSocket クライアントを内蔵。
  - **Azure AI Speech**：Azure Speech REST API に対応（リージョン・音声スタイル設定可能）。
  - **カスタム HTTP TTS**：Legado 互換のカスタム HTTP TTS ルールに対応。
  - **システムオフライン音声**：`AVSpeechSynthesizer` によるローカルオフラインフォールバック。
- **マルチロール（複数キャラクター）朗読**：ローカル解析ルール＋任意の LLM（OpenAI 互換 API）により、地の文・男性・女性・その他の話者を判定し、それぞれに異なるボイスを割り当て可能。
- **ロック画面・バックグラウンド再生**：`MPNowPlayingInfoCenter` および `MPRemoteCommandCenter` に完全対応し、ロック画面でのジャケット・章進捗表示やイヤホン操作が可能。
- **再生 UI 最適化**：歌詞風の複数段落コンテキスト表示とタップでのジャンプ再生、再生速度変更（0.8x〜2.0x）の即時反映、スリープタイマー（分指定／章末停止）、書籍ごとの音声キャッシュ管理に対応。

### 3. コンテンツ浄化＆AI フィルタリング
- **置換ルール（正規表現／キーワード）**：全体または書籍別に広告テキスト除去ルールを設定可能。画面表示と TTS 朗読の両方に同じフィルタが適用されます。
- **AI フィルタリング**：OpenAI 互換 API を利用して章内の広告文を自動検出・除外します。

### 4. WebDAV クラウドバックアップ＆同期
- 堅果云（Nutstore）、Alist、Nextcloud、各種 NAS などの標準 WebDAV サーバーに対応。接続テスト、手動バックアップ／復元、読書終了時の自動バックアップが可能です。
- バックアップ対象：書籍の読書／朗読位置、しおり、ハイライト・メモ、ブックソース、置換ルール、ブックリスト（`Scrolla/` フォルダに JSON 形式で保存。ローカル電子書籍ファイル本体は含みません）。

### 5. 読書統計＆本棚管理
- 本棚内検索、グループ管理、ピン留め、オンライン書籍の更新チェック、最近の履歴からのワンタップ再開。

---

## 主な特長・強み

1. **ネイティブ設計による高速動作と省電力**：SwiftUI + UIKit ハイブリッド構成と SwiftData により軽快に動作し、リーダー画面終了時には不要な状態監視を自動停止します。
2. **レート制限回避と途切れにくい TTS 再生**：
   - 初回再生時は「小バッチ（約 65 文字）」で即座に再生を開始し、以降は「大バッチ（約 240 文字）」へ自動統合してリクエスト頻度を約 5〜8 分の 1 に削減。
   - 順次プリフェッチ＋ `AVAudioPlayer` の事前デコードにより、段落間および章をまたぐシームレスな再生を実現。
   - 合成前に不要な引用符・装飾記号を除去しつつ句読点の自然な間を保持し、サーバー負荷を軽減。
   - バックグラウンド遷移時のタスク維持（`beginBackgroundTask`）、割り込み復帰リトライ、オンライン障害時の自動フォールバックを実装。
3. **Keychain による認証情報保護**：TTS API キー、AI API キー、WebDAV パスワードはすべて iOS Keychain（`Security.framework`）に暗号化保存されます。
4. **外部ライブラリ非依存**：Apple 標準フレームワークのみで完結しているため、依存関係トラブルなく Xcode でそのままビルドできます。

---

## 技術スタックとディレクトリ構成

### 技術スタック
| 分類 | 使用技術 / フレームワーク |
| :--- | :--- |
| 言語 | Swift 6.0（Strict Concurrency 対応） |
| UI | SwiftUI + UIKit（`UITableView` ベースのリフロー表示） |
| データ永続化 | SwiftData（`@Model`）、`UserDefaults`、ローカルファイルキャッシュ |
| セキュリティ | Security（iOS Keychain） |
| 音声・メディア制御 | AVFoundation（`AVAudioPlayer` / `AVAudioSession` / `AVSpeechSynthesizer`）、MediaPlayer |
| ネットワーク | `URLSession`（REST API、WebSocket、WebDAV `PROPFIND`/`MKCOL`/`PUT`/`GET`） |
| 書籍パーサー | 独自 EPUB（ZIP 解析）および TXT 章分割パーサー |

### ディレクトリ構成
```text
Scrolla/
├── App/                  # アプリエントリーポイント（ScrollaApp, ContentView）
├── Models/               # SwiftData モデルおよび設定（Book, EPUBModels, LegadoModels, ReaderSettings）
├── Services/             # コアサービス群（TTS、ブックソース、キャッシュ、WebDAV、パーサー、Keychain）
└── Views/                # 本棚、発見（ソース／ブックリスト）、リーダー、TTS プレイヤー、統計、設定画面
ScrollaTests/             # ユニットテスト
```

---

## 動作環境とビルド・デプロイ手順

### 動作環境
- **macOS**：対象 Xcode が動作する macOS
- **Xcode**：iOS 27 SDK / Swift 6.0 対応 Xcode（`IPHONEOS_DEPLOYMENT_TARGET = 27.0`）
- **実行環境**：iOS シミュレータまたは実機

### ビルド手順

1. **リポジトリをクローン**
   ```bash
   git clone https://github.com/<your-username>/Scrolla.git
   cd Scrolla
   ```

2. **Xcode でプロジェクトを開く**
   ```bash
   open Scrolla.xcodeproj
   ```

3. **署名設定（実機インストール時）**
   - `Scrolla` ターゲットの `Signing & Capabilities` を開き、`Automatically manage signing` を有効化。
   - ご自身の `Team` を選択し、`Bundle Identifier` を一意の値（例：`com.yourname.scrolla`）に変更してください。

4. **ビルド＆実行**
   - Xcode 上部でシミュレータまたは接続した iPhone を選択し、`Cmd + R` で実行します。

5. **CLI ビルド（任意）**
   ```bash
   xcodebuild -project Scrolla.xcodeproj \
     -scheme Scrolla \
     -destination 'platform=iOS Simulator,name=iPhone 16' \
     ARCHS=arm64 build
   ```

---

## 外部サービス設定ガイド

以下の機能は任意です。アプリ内の **「我的（設定）」** 画面から設定できます：

### 1. セルフホスト Edge TTS サーバー（推奨）
- オープンソースの [DejavuMoe/edgeTTS](https://github.com/DejavuMoe/edgeTTS) を Docker で起動し、リバースプロキシ経由で HTTPS 公開します：
  ```bash
  docker run -d --name edge-tts \
    -p 39013:39013 \
    -e PORT=39013 \
    -e API_KEY=your_random_secret_key \
    ghcr.io/dejavumoe/edgetts:latest
  ```
- アプリ内の **「语音引擎与朗读」→「Edge TTS（自建服务）」** に URL と `API_KEY` を入力すると、ヘルスチェックとサーバー側ボイス一覧の取得が利用できます。

### 2. Azure AI Speech / AI フィルタリング
- **Azure Speech**：サブスクリプションキーとリージョンを入力します。
- **AI フィルタリング／複数話者判定**：OpenAI 互換 API の `Base URL`、モデル名、`API Key` を入力します。

### 3. WebDAV クラウド同期
- **「WebDAV 云同步」** にてサーバー URL（例：`https://dav.jianguoyun.com/dav/`）、ユーザー名、アプリ用パスワードを入力し、接続確認後にバックアップ／復元を利用できます。

---

## 免責事項

- 本プロジェクトは個人学習および技術検証を目的として公開されています。
- ユーザーがインポートする書籍ファイルやサードパーティ製ブックソースの内容については、ユーザー自身の責任においてご利用ください。
- 外部 TTS や AI API を利用する場合は、各サービス提供元の利用規約に従ってください。
