# Lyrics Overlay

> **English summary:** A native macOS menu-bar app (Swift/AppKit/SwiftUI) that shows time-synced lyrics for whatever is playing (Apple Music, Spotify, YouTube Music web/app, local files) in the menu bar, a karaoke panel, a full-lyrics window, or under the notch. Lyrics come from LRCLIB/NetEase (then the YouTube Music page) with duration-based validation and a disk cache; a Cover Flow browses recent and queued tracks. Core parsing/sync logic is unit-tested (`swift test`). Originally prototyped in Python/PyObjC (tag `python-v0.5`).

macOS 메뉴바 가사 앱. 지금 재생 중인 곡의 싱크 가사를 메뉴바, 노래방 패널, 전체 가사 창, 노치 아래에 보여준다.

![전체 가사 창](docs/screenshots/full.png)

| 메뉴바 창 | 노래방 패널 · 노치 |
|---|---|
| ![메뉴바 창](docs/screenshots/menubar.png) | ![노래방 패널](docs/screenshots/karaoke.png)<br><br>![노치 아래 가사](docs/screenshots/notch.png)<br><br>![설정](docs/screenshots/settings_0.png) |

YT Music 앱에서 실제로 재생하면서 찍은 화면이다(가사: LRCLIB). 데모 데이터로 찍으려면 `scripts/snapshot.sh`를 쓴다.

![Cover Flow (데모 데이터)](docs/screenshots/coverflow.png)

전체 가사 창의 Cover Flow: 왼쪽은 들은 곡, 가운데가 지금 곡, 오른쪽은 YouTube Music 다음 곡(위 그림은 데모 데이터라 다음 곡이 없다).

**다운로드:** [Releases](https://github.com/nopgae/lyrics-overlay/releases/latest)에서 DMG를 받아 Applications로 끌어다 놓는다. 공증하지 않은 빌드라 처음 실행할 때 우클릭 → 열기가 필요하다.

## 기능

| 화면 | 내용 |
|---|---|
| 메뉴바 | 현재 가사(길이 조절). 클릭하면 앨범아트·재생 컨트롤·딜레이·플레이어 선택 창 |
| 노래방 패널 | 현재 줄이 왼쪽→오른쪽으로 채워지는 플로팅 패널. 앨범색 배경, 모든 Space와 전체화면 위에 표시 |
| 전체 가사 창 | 앨범색 메시 그라데이션 배경, 줄을 클릭하면 그 위치로 이동, 전체화면 지원 |
| Cover Flow | 들은 곡(최근 20곡, 앱을 다시 켜도 유지)과 YouTube Music 다음 곡을 커버로 넘겨 보기. 클릭 = 그 곡 가사, 더블클릭 = 그 곡 재생(YouTube Music), 6초 뒤 현재 곡으로 복귀 |
| 노치 | 메뉴바 아이콘이 노치에 가려지면 노치 아래로 가사를 표시 (설정: 끔/자동/항상) |
| 설정 | 일반·노래방·싱크·정보 |

지원 플레이어:

| 플레이어 | 읽는 방법 |
|---|---|
| Music.app, Spotify | AppleScript + 시스템 알림으로 곡 변경 즉시 감지 |
| YouTube Music 웹 (Safari/Chrome/Brave/Edge/Arc/Aside/ego) | 탭에서 JavaScript 실행 (대기열의 다음 곡 커버도 미리 받음) |
| YT Music.app 등 기타 앱 ("Other Apps") | 시스템 Now Playing (MediaRemote) |
| 로컬 파일 (⌘O) | 직접 재생, 같은 이름의 `.lrc` 사용 |

가사는 LRCLIB → NetEase 순으로 찾고, YouTube Music이면 마지막으로 페이지의 가사 탭(싱크 없음)을 읽는다. 곡 길이로 결과를 검증하고, 찾은 가사는 디스크에 캐시한다(`~/Library/Caches/com.nopgae.lyrics-overlay`).

커버가 400px보다 작으면(YT Music.app은 120px) iTunes Search API에서 1000px 커버를 찾아 바꾼다.

## 요구 사항

- macOS 14 이상 (전체 가사 창의 움직이는 배경은 macOS 15 이상)
- Xcode 16 이상 (Swift 5.9 toolchain)

## 빌드

```bash
scripts/build.sh               # build/Lyrics Overlay.app (release)
scripts/dmg.sh                 # build/Lyrics-Overlay-<버전>.dmg (Applications로 드래그해 설치)
OUT_DIR=/tmp/x scripts/dmg.sh  # 다른 폴더로 빌드 (build/의 실행 중인 앱을 덮어쓰지 않음)
scripts/run.sh                 # debug 빌드 후 실행 + 로그
swift test                     # 단위 테스트 (LIVE=1 이면 실제 LRCLIB·iTunes 호출 포함,
                               # node가 있으면 YouTube Music 페이지 스크립트도 가짜 페이지로 실행)
scripts/snapshot.sh OUT        # 데모 데이터로 각 화면 PNG 캡처 (화면 기록 권한 필요)
                               # 실제 재생 화면: LYRICS_WAIT=6 으로 곡·가사·앨범 아트를 받은 뒤 캡처
swift scripts/make_icon.swift  # 앱 아이콘 재생성
```

설치: `cp -R "build/Lyrics Overlay.app" /Applications/`

서명 없이(ad-hoc) 빌드하면 다시 빌드할 때마다 macOS가 자동화(Apple Events) 권한을 다시 묻는다.
`SIGN_IDENTITY="..." scripts/build.sh`처럼 고정 인증서를 쓰면 권한이 유지된다.

YouTube Music 웹(Chromium 계열)은 브라우저 메뉴 View → Developer → **Allow JavaScript from Apple Events**를 켜야 한다.
켜지 않아도 "Other Apps"(시스템 Now Playing)로 대부분 잡힌다.

## 한계

- 기본 빌드는 ad-hoc 서명이고 공증(notarization)을 하지 않아, 다른 Mac에서 DMG로 설치하면 처음 실행 시 Gatekeeper 경고가 뜬다.
- 시스템 Now Playing은 비공개 프레임워크(MediaRemote)를 `/usr/bin/perl` 경유로 읽는 우회 방식이라 macOS 업데이트로 깨질 수 있다.
- 가사 싱크 품질은 LRCLIB/NetEase에 올라온 LRC에 의존한다. 가사가 없거나 타이밍이 틀린 곡은 딜레이 조절로만 보정된다.
- YouTube Music 웹 연동(현재 곡·대기열·가사 탭·더블클릭 재생)은 페이지 구조를 읽는 방식이라 YouTube Music 화면 개편으로 깨질 수 있다.

## 구조

- `Sources/LyricsCore`: LRC 파싱, 싱크, 가사 검색/캐시, 고해상도 커버 검색. AppKit이 없어서 단위 테스트 대상
- `Tests/LyricsOverlayTests`: 앱 쪽 순수 로직과 YouTube Music 페이지 스크립트(node) 테스트
- `Sources/LyricsOverlay/Players`: 플레이어 연동. AppleScript는 직렬 큐 하나에서만 실행
- `Sources/NowPlayingHelper`: 시스템 Now Playing을 읽는 라이브러리. macOS 15.4부터 MediaRemote가
  Apple 서명 프로세스에만 응답하므로 `/usr/bin/perl` 안에서 실행되고 JSON 줄로 결과를 보낸다
- `Sources/LyricsOverlay/LyricsModel.swift`: 상태, 폴링/알림, 다음 줄까지 대기하는 타이머
- `Sources/LyricsOverlay/Views`, `*Panel.swift`, `*Window.swift`: 화면 (`CoverFlowView.swift`: Cover Flow)
- `docs/HANDOFF.md`: 이어서 작업할 때 볼 인계 문서(검증 방법, 미검증 항목)
- `docs/LYRIC_FEVER_NOTES.md`: Lyric Fever 소스 분석 노트

## 이전 버전

첫 버전은 Python(PyObjC)으로 만들었다. 마지막 Python 버전은 `python-v0.5` 태그에 남아 있다.

UI 레이아웃은 [Lyric Fever](https://github.com/aviwad/LyricFever) (MIT)를 참고했다.
