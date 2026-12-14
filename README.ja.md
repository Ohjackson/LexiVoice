<p align="center">
  <img src="assets/icon.png" width="128" height="128" alt="LexiVoice アイコン">
</p>

<h1 align="center">LexiVoice</h1>

<p align="center">
  AI との会話で英語(と日本語)を学ぶための、macOS 用ローカル読み上げアプリです。メニューバーでオンにしておくと、新しい AI の回答や選択したテキストを一文ずつ読み上げます。
</p>

<p align="center">
  <img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B-black">
  <img alt="Apple Silicon" src="https://img.shields.io/badge/Apple%20Silicon-only-555555">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138">
  <img alt="Python 3.12" src="https://img.shields.io/badge/Python-3.12-3776AB">
  <img alt="Runs offline" src="https://img.shields.io/badge/runs-offline-brightgreen">
  <img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-blue">
</p>

<p align="center">
  <a href="README.md">English</a> · <a href="README.ko.md">한국어</a> · <b>日本語</b>
</p>

## なぜ作ったか

ChatGPT や Claude に英語で質問すると長い回答が返ってきますが、目で読むだけになります。覚えたい単語があってもメモアプリに単語だけを写し、その単語が使われていた文は残りません。macOS 標準の音声は平板で、回答に混ざった日本語の行は飛ばされます。LexiVoice は Mac の中で動く自然なニューラル音声で AI の回答や選択したテキストを読み上げ、保存した単語をその文と一緒に残します。アカウントもクラウド TTS もサブスクリプションも不要です。

## 機能

- **AI の回答を自動で読む。** Safari、Chrome 系ブラウザ、Claude・Codex などのデスクトップアプリに新しく出てくる回答をアクセシビリティ API で見つけ、表示されるそばから読み上げます。質問、過去の会話、フッターは読みません。
- **選択したテキストを読む。** どのアプリでも、テキストをドラッグ、ダブルクリック、トリプルクリックするとその位置から読みます。
- **英語・日本語の音声。** 一文ごとにその言語の音声で読みます。英語の音声 13 種と日本語の `jf_alpha`(Kokoro-82M、MLX)があります。ほかの言語の文は画面に残りますが音は出ません。
- **日本語の朗読音声(オプション)。** Qwen3-TTS による朗読用の女性・男性音声 2 種を追加できます(約 3 GB)。[日本語の音声](#日本語の音声)を参照してください。
- **学習用プレイヤー。** 読んでいる文と単語をハイライトし、文をクリックすると読み直し、ショートカットで文を移動できます。
- **単語帳。** 単語を文・出典・日付と一緒に保存します。検索、メモ、バックアップ、CSV・JSON・Anki TSV・Markdown への書き出しに対応します。**Copy for AI** は単語を表としてコピーし、ChatGPT や Claude にそのまま貼り付けられます。
- **Safari の右クリックメニュー。** 単語を選んで右クリックすると、読み上げや、単語の横に macOS 辞書の意味を表示できます。単語帳アプリ Pickle がインストールされていれば、単語と文を Pickle に保存する項目も表示されます(ない場合は表示されません)。
- **データは Mac の外に出ない。** 初回起動時に一度ダウンロードしたあとは、何も Mac の外へ送りません。音声サーバーは 127.0.0.1 でのみ待ち受け、起動ごとに変わるトークンがないと応答しません。

## インストール

Apple Silicon 搭載 Mac、macOS 15 以降、初回起動時のインターネット接続、約 1.7 GB の空き容量が必要です。

### 1 行でインストール(おすすめ)

同じ行をもう一度実行するとアップデートされます。

```bash
curl -fsSL https://raw.githubusercontent.com/Ohjackson/LexiVoice/main/scripts/install-latest.sh | bash
```

最新リリースをダウンロードして `/Applications/LexiVoice.app` にインストールし(古いバージョンは置き換え)、起動します。

### ダウンロード

1. [Releases](https://github.com/Ohjackson/LexiVoice/releases) から `LexiVoice-<バージョン>.dmg` をダウンロードします。
2. 開いて **LexiVoice** を **Applications** にドラッグします。
3. 開発用証明書で署名しており公証(notarize)していないため、初回起動がブロックされます。システム設定 › プライバシーとセキュリティ › **このまま開く** で許可するか、次を実行します。
   ```bash
   xattr -dr com.apple.quarantine /Applications/LexiVoice.app
   ```

### 初回起動

1. アプリが自分で準備します。専用の Python、音声パッケージ、Kokoro のモデルと音声をダウンロードします(約 1 GB、速い回線で 1 分ほど)。進み具合はメニューバーに表示されます。Homebrew やシステムの Python は不要です。
2. システム設定 › プライバシーとセキュリティ › **アクセシビリティ** が自動で開きます。LexiVoice の横のスイッチをオンにしてください。macOS はアプリが代わりにオンにすることを許可していません。オンにすると使い方ウィンドウに緑のチェックが出ます。
3. 右クリックメニューを使うには、Safari › 設定 › 機能拡張 で LexiVoice をオンにし、Web サイトへのアクセスを許可します。

インターネットがないなどの理由で準備に失敗したら、メニューの **Retry Setup** を選びます。ログは `~/Library/Logs/LexiVoice/setup.log` です。

### ソースからビルド

Xcode Command Line Tools(`xcode-select --install`)と [uv](https://docs.astral.sh/uv/) が必要です。

```bash
git clone https://github.com/Ohjackson/LexiVoice.git
cd LexiVoice
./scripts/install.sh    # server/.venv、モデルのダウンロード、このチェックアウトを使う開発用ビルド
./scripts/start.sh      # 開発用ビルドを起動
```

`./scripts/package.sh` は `dist/LexiVoice-<バージョン>.dmg` を作ります。

### アンインストール

LexiVoice を終了してから次を実行します。単語帳も削除されるので、先に書き出しておいてください。アクセシビリティの一覧からも LexiVoice を削除します。

```bash
rm -rf /Applications/LexiVoice.app "$HOME/Library/Application Support/LexiVoice" "$HOME/Library/Logs/LexiVoice"
```

## 使い方

メニューバーのアイコンがオン・オフのスイッチです。オフのあいだは何も取得せず、読み上げません。メニューでは速度(Speed)、英語の音声(Voice)、日本語の音声(Japanese Voice)、AI 回答の自動読み上げ、ドラッグ読み上げ、読み上げる言語(Spoken Languages)を変えられます。

| ショートカット | 動作 |
| --- | --- |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>A</kbd> | LexiVoice のオン・オフ |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>Space</kbd> | 再生 / 一時停止 |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>←</kbd> / <kbd>→</kbd> | 前の文 / 次の文 |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>R</kbd> | 文を読み直す |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>.</kbd> | 停止 |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>L</kbd> | 最新の回答へ移動 |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>E</kbd> | 選択したテキストを読む |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>S</kbd> | 選択した単語を保存 |
| <kbd>⌘</kbd> <kbd>;</kbd> または <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>P</kbd> | プレイヤーの表示・非表示 |

プレイヤーで文をクリックすると読み直します。単語を選んで <kbd>⌘</kbd> <kbd>S</kbd> で保存、または右クリック › Save with Note… でメモ付きで保存します。本のボタンかメニュー › **Vocabulary…** で単語帳を開きます。メニュー › **How to Use LexiVoice…** で同じ案内をアプリ内で見られます。

> [!NOTE]
> 声に出して読むのは英語と日本語だけで、一文ごとに判定します。複数の言語が混ざった文はどちらか一方の言語でまとめて読み、漢字だけの文は中国語の可能性があるため読みません。

## 日本語の音声

| 音声 | エンジン | インストール |
| --- | --- | --- |
| `jf_alpha`(既定) | Kokoro-82M | 初回起動の準備に含まれる |
| 朗読 女性(`female_calm`) | Qwen3-TTS 1.7B | メニュー › Japanese Voice › Install Japanese Narrator Voices…(約 3 GB) |
| 朗読 男性(`male_calm`) | Qwen3-TTS 1.7B | 上と同じダウンロード |

メニュー › Japanese Voice で音声を選びます。朗読音声も速度設定に従い、声の高さは変わりません。英語だけを聞きたい場合は Spoken Languages で Japanese をオフにします。

## データの保存場所

```
~/Library/Application Support/LexiVoice/vocabulary.sqlite3   # 単語帳
~/Library/Application Support/LexiVoice/                     # 専用 Python、モデル、音声
~/Library/Logs/LexiVoice/                                     # 準備・サーバーのログ
```

Vocabulary… › Backup でデータベースをコピーできます。アプリをアップデートすると音声サーバーの環境だけを合わせ直し、単語帳はそのまま残ります。

## 開発

```bash
./scripts/install.sh            # server/.venv、モデル、開発用ビルド
./scripts/start.sh              # このチェックアウトで開発用ビルドを起動
./scripts/start.sh --debug-log  # デバッグログを有効にして起動
```

`cd app && swift test` で Swift のユニットテスト(画面の読み取り、文分割、回答の追跡、再生、単語帳)を、`cd server && uv run pytest` で音声サーバーのテストを実行します。`tests/e2e/stream.html` はエンドツーエンド確認用のローカルなストリーミングチャットページ、`bench/bench.py` は遅延、実時間比、メモリ、単語誤り率を測ります。

| パス | 役割 |
| --- | --- |
| `app/Sources/LexiVoiceCore` | 画面の読み取り(アクセシビリティ)、文分割、回答の追跡、再生、単語帳、TTS クライアント |
| `app/Sources/LexiVoice` | メニューバーアプリとウィンドウ |
| `server/` | ループバック専用の FastAPI 音声サーバー:kokoro(MLX、既定)、kokoro-onnx、qwen3-ja、pocket |
| `safari/` | アプリに組み込まれる Safari Web 機能拡張 |
| `scripts/` | インストール、ビルド、パッケージ、起動のスクリプト |
| `docs/` | [構成](docs/ARCHITECTURE.md)、[検証](docs/VERIFICATION.md)、[制限とバックログ](docs/LIMITATIONS_AND_BACKLOG.md)(英語) |

## 同梱コンポーネントのライセンス

- Kokoro の重み:Apache-2.0。mlx-audio、kokoro-onnx:MIT。misaki:Apache-2.0。
- espeak-ng:GPL-3。初回起動時に `espeakng-loader` パッケージの独立した共有ライブラリとしてインストールされ、アプリにはリンクされません。
- Pocket TTS(オプション):重み CC-BY-4.0、一部の音声 CC-BY-NC。

## ライセンス

[MIT](LICENSE) © 2026 Jaehyun Ahn
