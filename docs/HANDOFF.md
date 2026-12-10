# 인계 문서 (작업을 이어받는 사람·에이전트용)

최종 갱신: 2026-12-11. 기능 소개는 README, 변경 내역은 CHANGELOG.

## 지금 상태
- `main`: 1.0.0 이후 Cover Flow·YouTube Music 연동까지 병합됨(3450ad0).
- `nightly-1211`: 리뷰 수정, 테스트 55개, 1.1.0 릴리스 준비 초안. 로컬 브랜치만, push 안 함.
- 1.1.0은 아직 태그·릴리스 안 함. Info.plist는 1.1.0 (build 2).

## 검증하는 법
| 무엇을 | 명령 | 비고 |
|---|---|---|
| 전체 테스트 | `swift test` | 55개. `LIVE=1`이면 LRCLIB·iTunes 실제 호출 포함 |
| YouTube Music 페이지 스크립트 | `swift test --filter YouTubeMusicScriptTests` | node 필요. Swift 소스의 JS 문자열을 가짜 DOM에서 실행 |
| AppleScript 문법 | `swift test --filter AppleScriptCompileTests` | 설치된 플레이어·브라우저 사전으로 컴파일만(이벤트 안 보냄) |
| 화면 | `scripts/snapshot.sh OUT` | 데모 데이터로 13장(광고 상태 karaoke_ad·notch_ad 포함). 화면 기록 권한 필요 |
| 릴리스 빌드 | `OUT_DIR=/tmp/x scripts/dmg.sh` | build/의 실행 중인 앱을 덮어쓰지 않음 |
| 경고 | `swift build 2>&1 \| grep -c warning:` | 0이어야 함 (debug·release) |

## 구조에서 알아야 할 것
- 플레이어 우선순위: Music → Spotify → YouTube Music(브라우저) → 시스템 Now Playing. 재생 중인 소스가 멈춘 소스를 이긴다. YouTube Music 광고 중에는 YouTube Music 스냅샷(`isAd`)이 이겨서 지금 곡을 멈춘 채 유지한다.
- YouTube Music 웹은 AppleScript로 탭에 JS를 실행해 읽는다. JS 문자열은 `YouTubeMusicPlayer`의 `static let ...JS`. Chromium은 `execute t javascript`, Safari는 `do JavaScript ... in t`.
- YouTube Music은 곡을 끊김 없이 이어 재생하며 `<video>.currentTime`이 누적된다. 시간은 `#movie_player` API → 재생바 "1:23 / 3:45" 순으로 읽는다.
- 가사: LRCLIB → NetEase → (YouTube Music이면) 페이지 가사 탭. 찾은 결과는 `~/Library/Caches/com.nopgae.lyrics-overlay/lyrics/`에 제목+아티스트 키로 저장하고, 곡 길이를 함께 넣어 ±3초 안에서만 쓴다(길이가 다른 버전은 다시 검색하고 덮어씀).
- 커버: 400px 미만이면 iTunes Search API(US 스토어)에서 1000px로 교체. 대기열 커버는 Google CDN 크기를 544px로 바꿔 받는다.

## 알려진 한계·미검증
- 12/11 실페이지 대조(Aside, 재생·소리 없이, 앱의 JS 문자열 그대로 실행): 제목·아티스트·커버(mediaSession), 재생바 `.time-info`·`.title`·`.byline a`, `#movie_player`의 getCurrentTime/getDuration/seekTo, 가사 탭 열기→읽기(3143자)→원래 탭 복귀, 대기열 `selected`·`play-button-state`, 재생 버튼 `ytmusic-play-button-renderer`(존재만) 확인. 탭 순서는 Up next/Lyrics/**Comments**/Related.
- 그때 고친 것: 대기열 항목마다 다른 버전(뮤직비디오↔곡)이 숨은 `#counterpart-renderer`로 붙어 있어 중복·영상판이 섞였음 → 제외. 화면 밖 항목의 img는 1px 자리표시라 커버가 1/49만 나왔음 → 항목 `data.thumbnail`에서 가져와 49/49.
- 여전히 미확인: 광고 클래스(`ad-showing`, 재생해야 보임), 재생 버튼 클릭 결과(누르면 재생됨), 브라우저 AppleScript의 `execute javascript`에서도 항목 `data`가 보이는지(안 보이면 예전처럼 img로 폴백).
- Spotify: 이 Mac에 설치되어 있지 않아 컴파일 테스트도 건너뜀.
- Music.app: 1.0.0부터 스크립트가 컴파일되지 않아 동작하지 않았음(`st` 예약어). nightly에서 고침. 실제 재생으로는 미확인.
- Cover Flow 기록은 `.../history/history.json`과 커버 JPEG(최근 20곡)로 유지. 앱을 켜면 마지막 곡이 재생 전에도 "Now Playing" 자리에 보인다.
- `LyricsModel(sources:fetcher:historyDirectory:)`: 테스트는 가짜 소스·오프라인 fetcher·임시 폴더(또는 nil)를 넘긴다. 기본값은 실제 경로이니 테스트에서 빠뜨리지 말 것.
- 서명: 기본 ad-hoc. 다시 빌드할 때마다 자동화 권한을 다시 묻는다. 고정 인증서는 `SIGN_IDENTITY`.

## 하지 말 것 (이 Mac에서 사용자가 거절했거나 위험한 것)
- 실행 중인 앱 종료(`pkill`), `osascript`로 브라우저에 JS 실행, System Events 클릭, `log stream`, 스냅샷 외 화면 캡처.
- `scripts/build.sh`를 OUT_DIR 없이 실행: build/의 사용자가 쓰는 앱을 덮어쓴다.
