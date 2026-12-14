<p align="center">
  <img src="assets/icon.png" width="128" height="128" alt="LexiVoice 아이콘">
</p>

<h1 align="center">LexiVoice</h1>

<p align="center">
  AI 대화로 영어(와 일본어)를 공부하는 macOS용 로컬 읽어 주기 앱입니다. 메뉴 막대에서 켜 두면 새 AI 응답이나 선택한 글을 문장마다 읽어 줍니다.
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
  <a href="README.md">English</a> · <b>한국어</b> · <a href="README.ja.md">日本語</a>
</p>

## 왜 만들었나

ChatGPT나 Claude에게 영어로 물어보면 긴 답이 오지만 눈으로만 읽게 됩니다. 기억하고 싶은 단어가 나와도 메모 앱에 단어만 옮기고, 그 단어가 쓰인 문장은 잃어버립니다. macOS 기본 음성은 딱딱하고, 답에 섞인 일본어 줄은 건너뜁니다. LexiVoice는 Mac 안에서 도는 자연스러운 신경망 음성으로 AI 응답과 선택한 글을 읽어 주고, 저장한 단어를 그 문장과 함께 남깁니다. 계정도, 클라우드 TTS도, 구독도 없습니다.

## 기능

- **AI 응답을 알아서 읽기.** Safari, Chrome 계열 브라우저, Claude·Codex 같은 데스크톱 앱에 새로 올라오는 응답을 손쉬운 사용(Accessibility) API로 찾아, 올라오는 대로 읽습니다. 질문, 이전 대화, 하단 안내문은 읽지 않습니다.
- **선택한 글 읽기.** 어느 앱에서든 글을 드래그하거나 더블·트리플 클릭하면 그 자리부터 읽습니다.
- **영어·일본어 음성.** 문장마다 그 언어의 음성으로 읽습니다. 영어 음성 13개와 일본어 `jf_alpha`(Kokoro-82M, MLX)가 있습니다. 다른 언어 문장은 화면에만 남고 소리는 나지 않습니다.
- **일본어 낭독 음성 (선택).** Qwen3-TTS로 만든 낭독 여성·남성 음성 2개를 더 설치할 수 있습니다(약 3GB). [일본어 음성](#일본어-음성)을 보세요.
- **학습 플레이어.** 지금 읽는 문장과 단어를 강조하고, 문장을 누르면 다시 읽고, 단축키로 문장을 오갑니다.
- **단어장.** 단어를 문장·출처·날짜와 함께 저장합니다. 검색, 메모, 백업, CSV·JSON·Anki TSV·Markdown 내보내기를 지원합니다. **Copy for AI**는 단어를 표로 복사해 ChatGPT나 Claude에 바로 붙여 넣게 합니다.
- **Safari 우클릭 메뉴.** 단어를 고르고 우클릭해 듣거나, 단어 옆에서 macOS 사전 뜻을 봅니다. Pickle 단어장 앱이 설치돼 있으면 단어와 문장을 Pickle에 저장하는 항목이 하나 더 생기고, 없으면 그 항목은 보이지 않습니다.
- **기기 밖으로 나가지 않음.** 첫 실행 때 한 번 내려받은 뒤에는 아무것도 Mac 밖으로 보내지 않습니다. 음성 서버는 127.0.0.1에서만 열리고, 실행마다 바뀌는 토큰이 있어야 응답합니다.

## 설치

Apple Silicon Mac, macOS 15 이상, 첫 실행 때 인터넷, 디스크 약 1.7GB가 필요합니다.

### 한 줄 설치 (권장)

같은 줄을 다시 실행하면 업데이트됩니다.

```bash
curl -fsSL https://raw.githubusercontent.com/Ohjackson/LexiVoice/main/scripts/install-latest.sh | bash
```

최신 릴리즈를 받아 `/Applications/LexiVoice.app`에 설치하고(이전 버전은 교체) 실행합니다.

### 내려받기

1. [Releases](https://github.com/Ohjackson/LexiVoice/releases)에서 `LexiVoice-<버전>.dmg`를 받습니다.
2. 열어서 **LexiVoice**를 **Applications**로 끌어 넣습니다.
3. 개발 인증서로 서명했고 공증(notarize)은 하지 않아서 첫 실행이 막힙니다. 시스템 설정 › 개인정보 보호 및 보안 › **그래도 열기**로 허용하거나 아래를 실행합니다.
   ```bash
   xattr -dr com.apple.quarantine /Applications/LexiVoice.app
   ```

### 첫 실행

1. 앱이 스스로 준비합니다. 전용 Python, 음성 패키지, Kokoro 모델과 음성을 받습니다(약 1GB, 빠른 회선에서 1분 정도). 진행 상황은 메뉴 막대에 보입니다. Homebrew나 시스템 Python은 필요 없습니다.
2. 시스템 설정 › 개인정보 보호 및 보안 › **손쉬운 사용**이 자동으로 열립니다. LexiVoice 옆 스위치를 켭니다. macOS는 앱이 대신 켜는 것을 허용하지 않습니다. 켜면 사용법 창에 초록 체크가 뜹니다.
3. 우클릭 메뉴를 쓰려면 Safari › 설정 › 확장 프로그램에서 LexiVoice를 켜고 웹사이트 접근을 허용합니다.

인터넷이 없는 등의 이유로 준비가 실패하면 메뉴에서 **Retry Setup**을 누릅니다. 로그는 `~/Library/Logs/LexiVoice/setup.log`입니다.

### 소스에서 빌드

Xcode Command Line Tools(`xcode-select --install`)와 [uv](https://docs.astral.sh/uv/)가 필요합니다.

```bash
git clone https://github.com/Ohjackson/LexiVoice.git
cd LexiVoice
./scripts/install.sh    # server/.venv, 모델 받기, 이 체크아웃을 쓰는 개발용 앱 빌드
./scripts/start.sh      # 개발용 앱 실행
```

`./scripts/package.sh`는 `dist/LexiVoice-<버전>.dmg`를 만듭니다.

### 삭제

LexiVoice를 끈 뒤 아래를 실행합니다. 단어장도 지워지므로 먼저 내보내 두세요. 손쉬운 사용 목록에서도 LexiVoice를 지웁니다.

```bash
rm -rf /Applications/LexiVoice.app "$HOME/Library/Application Support/LexiVoice" "$HOME/Library/Logs/LexiVoice"
```

## 사용법

메뉴 막대 아이콘이 켜기·끄기 스위치입니다. 꺼져 있으면 아무것도 가져오거나 읽지 않습니다. 메뉴에서 속도(Speed), 영어 음성(Voice), 일본어 음성(Japanese Voice), AI 응답 자동 읽기, 드래그 읽기, 읽을 언어(Spoken Languages)를 바꿉니다.

| 단축키 | 동작 |
| --- | --- |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>A</kbd> | LexiVoice 켜기·끄기 |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>Space</kbd> | 재생 / 일시정지 |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>←</kbd> / <kbd>→</kbd> | 이전 / 다음 문장 |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>R</kbd> | 문장 다시 읽기 |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>.</kbd> | 멈춤 |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>L</kbd> | 가장 최근 응답으로 이동 |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>E</kbd> | 선택한 글 읽기 |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>S</kbd> | 선택한 단어 저장 |
| <kbd>⌘</kbd> <kbd>;</kbd> 또는 <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>P</kbd> | 플레이어 보이기·숨기기 |

플레이어에서 문장을 누르면 다시 읽습니다. 단어를 고르고 <kbd>⌘</kbd> <kbd>S</kbd>로 저장하거나, 우클릭 › Save with Note…로 메모와 함께 저장합니다. 책 버튼이나 메뉴 › **Vocabulary…**가 단어장을 엽니다. 메뉴 › **How to Use LexiVoice…**에서 같은 안내를 앱 안에서 볼 수 있습니다.

> [!NOTE]
> 소리 내어 읽는 언어는 영어와 일본어뿐이고, 문장마다 판별합니다. 여러 언어가 섞인 문장은 한 언어로 통째로 읽고, 한자만 있는 글은 중국어일 수 있어 읽지 않습니다.

## 일본어 음성

| 음성 | 엔진 | 설치 |
| --- | --- | --- |
| `jf_alpha` (기본) | Kokoro-82M | 첫 실행 준비에 포함 |
| 낭독 여성 (`female_calm`) | Qwen3-TTS 1.7B | 메뉴 › Japanese Voice › Install Japanese Narrator Voices… (약 3GB) |
| 낭독 남성 (`male_calm`) | Qwen3-TTS 1.7B | 위와 같은 다운로드 |

메뉴 › Japanese Voice에서 음성을 고릅니다. 낭독 음성도 속도 설정을 따르고, 음높이는 그대로입니다. 영어만 듣고 싶으면 Spoken Languages에서 Japanese를 끕니다.

## 데이터 위치

```
~/Library/Application Support/LexiVoice/vocabulary.sqlite3   # 단어장
~/Library/Application Support/LexiVoice/                     # 전용 Python, 모델, 음성
~/Library/Logs/LexiVoice/                                     # 준비·서버 로그
```

Vocabulary… › Backup으로 데이터베이스를 복사해 둘 수 있습니다. 앱을 업데이트하면 음성 서버 환경만 다시 맞추고 단어장은 그대로 둡니다.

## 개발

```bash
./scripts/install.sh            # server/.venv, 모델, 개발용 앱 빌드
./scripts/start.sh              # 이 체크아웃으로 개발용 앱 실행
./scripts/start.sh --debug-log  # 디버그 로그를 켜고 실행
```

`cd app && swift test`는 Swift 단위 테스트(화면 읽기, 문장 나누기, 응답 추적, 재생, 단어장)를, `cd server && uv run pytest`는 음성 서버 테스트를 돌립니다. `tests/e2e/stream.html`은 끝에서 끝까지 확인하는 로컬 스트리밍 채팅 페이지이고, `bench/bench.py`는 지연, 실시간 배율, 메모리, 단어 오류율을 잽니다.

| 경로 | 역할 |
| --- | --- |
| `app/Sources/LexiVoiceCore` | 화면 읽기(Accessibility), 문장 나누기, 응답 추적, 재생, 단어장, TTS 클라이언트 |
| `app/Sources/LexiVoice` | 메뉴 막대 앱과 창 |
| `server/` | 루프백 전용 FastAPI 음성 서버: kokoro(MLX, 기본), kokoro-onnx, qwen3-ja, pocket |
| `safari/` | 앱에 들어가는 Safari 웹 확장 프로그램 |
| `scripts/` | 설치, 빌드, 패키징, 실행 스크립트 |
| `docs/` | [구조](docs/ARCHITECTURE.md), [검증](docs/VERIFICATION.md), [한계와 백로그](docs/LIMITATIONS_AND_BACKLOG.md) (영어) |

## 포함된 구성 요소의 라이선스

- Kokoro 가중치: Apache-2.0. mlx-audio, kokoro-onnx: MIT. misaki: Apache-2.0.
- espeak-ng: GPL-3. 첫 실행 때 `espeakng-loader` 패키지의 별도 공유 라이브러리로 설치되며 앱에 링크되지 않습니다.
- Pocket TTS (선택): 가중치 CC-BY-4.0, 일부 음성 CC-BY-NC.

## 라이선스

[MIT](LICENSE) © 2026 Jaehyun Ahn
