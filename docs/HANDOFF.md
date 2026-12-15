# 인계 문서 (작업을 이어받는 사람·에이전트용)

최종 갱신: 2026-12-11. 기능 소개는 README, 변경 내역은 CHANGELOG.

## 아침 병합 판단표 (nightly-1211 → main)

브랜치는 통째로 병합하는 게 맞다(커밋끼리 서로 기대고 있음). 위험이 '중' 이상이거나 확인이 '필요'인 줄만 보면 된다.
전체 검증: `swift test` 59개 통과(2개는 LIVE라 건너뜀), 경고 0(debug·release), 스냅샷 13장 확인. 릴리스 바이너리에 데모·스냅샷 코드 없음(strings로 확인).

| 커밋 | 바뀐 동작 (사용자가 느끼는 것) | 위험 | 사용자 확인 | 병합 |
|---|---|---|---|---|
| 998a443 | Cover Flow가 가까운 커버(±15)만 그림 → 대기열 길어도 덜 버벅임. 스크롤 감시 누수 수정. 대기열 커버 iTunes 조회는 앞 3곡만(속도 제한 보호) | 낮음 | 불필요 | 권장 |
| c63fb46 | 없음(테스트만 추가) | 없음 | 불필요 | 권장 |
| 482e87f | 버전 1.1.0 (build 2), CHANGELOG·README 갱신. build.sh·dmg.sh에 OUT_DIR | 낮음: 1.1.0 태그·릴리스는 아직 안 함 | 릴리스할지 결정 | 권장 |
| 77aa6f3 | 곡이 바뀌는 중에 읽은 YTM 페이지 가사가 다른 곡 가사로 저장되던 문제 수정. 가사 탭을 연 뒤 원래 보던 탭으로 되돌림. 광고 중엔 곡을 멈춘 상태로 유지 | 낮음 | 불필요 | 권장 |
| 75a0bff | **Music.app이 1.0.0부터 읽히지 않던 버그 수정**(스크립트 예약어). 이제 Music으로 재생하면 가사가 뜨고, Music이 재생 중이면 YTM보다 우선 | 낮음: 12/11 17시 실제 재생(Music.app, NewJeans "Ditto")으로 확인, 소스 "Music"으로 잡히고 LRCLIB 싱크 가사 69줄이 메뉴바·노래방·노치·전체 창에 표시 | 완료 | 권장 |
| e50298b | 없음(스냅샷 스크립트 안정화) | 없음 | 불필요 | 권장 |
| d839701 | 없음(인계 문서) | 없음 | 불필요 | 권장 |
| 4a099f0 | 같은 제목·아티스트의 길이 다른 버전(라디오 에디트 등)에 다른 쪽 가사가 나오던 문제 수정. 기존 가사 캐시는 그대로 읽힘 | 낮음: 두 버전을 번갈아 들으면 가사를 다시 검색(틀린 가사는 안 나옴) | 불필요 | 권장 |
| c0609bc | YTM 광고 중 메뉴바·노래방·노치에 "Ad playing" | 중: 광고 감지 클래스가 실페이지 미확인 → 못 잡으면 예전처럼 광고가 곡으로 보임(새로 망가지는 건 없음) | 있으면 좋음: 광고 나올 때 "Ad playing" 뜨는지 | 권장 |
| 484dcfc | 없음(모델에 테스트용 주입 경로, 광고 상태 테스트) | 없음 | 불필요 | 권장 |
| 39566df | Cover Flow 기록(최근 20곡·커버)이 앱을 다시 켜도 남음. 켠 직후엔 지난 마지막 곡이 Now Playing 자리에 보임 | 낮음: 캐시 폴더에 JPEG 20장 이하 | 불필요 | 권장 |
| 49877f8 | 없음(문서) | 없음 | 불필요 | 권장 |
| 148f558 | 실제 YTM 페이지와 대조해 고침: **대기열에 숨은 뮤직비디오판이 섞여 중복되던 것 제거**(더블클릭 시 영상판 재생 방지), **대기열 커버 1/49 → 49/49** | 낮음: 브라우저 AppleScript 경로에서 항목 data가 안 보이면 예전처럼 동작 | 있으면 좋음: YTM 재생 중 Cover Flow 오른쪽 커버가 다 뜨는지 | 권장 |

| 2eab0c4 | 전체 교차 점검 수정: 광고 중 플레이어가 사라지면 "Ad playing"이 계속 남던 것 해제, 재시작 후 아무것도 안 들을 때 복원된 곡 캡션 "Now Playing" → "Last Played", 릴리스 빌드 경고 1개 제거 | 낮음 | 불필요 | 권장 |

**결론:** Music.app 확인까지 끝남(12/11) → 통째로 병합 권장.

## 지금 상태
- `main`: 12/11 nightly-1211을 fast-forward로 병합함(로컬만, origin에는 아직 3450ad0). 병합 후 테스트 59개 통과, 경고 0(debug·release, 새 빌드 폴더로 전체 빌드).
- 1.1.0: 12/15 태그 v1.1.0·GitHub 릴리스(DMG, ad-hoc 서명·공증 안 함).
- 1.1.1: 12/16 로컬 준비만(버전·CHANGELOG·DMG `dist/release-1.1.1/`). NetEase 쿠키 때문에 엉뚱한 가사/가사 없음 → 쿠키 안 남김·제목 확인. LRCLIB가 instrumental로 표시한 곡은 자유 검색 1회. push·태그·릴리스는 사용자 승인 대기(승인되면 `scripts/release.sh --yes`). DMG 고정: sha256 `fc17c5f67ed4634a5b260c721e0277817fba4536c4d9a36d605139eabbf5ac31` — 1.1.1에는 더 코드 넣지 않음.
- 1.1.2 후보:
  - "Sped Up"·"Slowed (+ Reverb)"·"Nightcore" 표기: 길이가 원곡과 달라 ±3초에 걸림. 원곡 가사를 속도 비율로 늘이거나 줄일지, 그냥 없음으로 둘지 판단 필요. `splitArtist`의 버전 표기 목록에도 추가.
  - NetEase·LRCLIB 실패율 기록: 요청 실패(타임아웃·429·5xx)와 "없음"을 os_log로 세어, 쿠키 버그 같은 이상을 숫자로 알아차리게.
- 남은 확인: YouTube Music 재생 중 Cover Flow 오른쪽(다음 곡) 커버가 다 뜨는지(148f558).

## 검증하는 법
| 무엇을 | 명령 | 비고 |
|---|---|---|
| 전체 테스트 | `swift test` | 71개. `LIVE=1`이면 LRCLIB·iTunes 실제 호출 포함 |
| YouTube Music 페이지 스크립트 | `swift test --filter YouTubeMusicScriptTests` | node 필요. Swift 소스의 JS 문자열을 가짜 DOM에서 실행 |
| AppleScript 문법 | `swift test --filter AppleScriptCompileTests` | 설치된 플레이어·브라우저 사전으로 컴파일만(이벤트 안 보냄) |
| 화면 | `scripts/snapshot.sh OUT` | 데모 데이터로 13장(광고 상태 karaoke_ad·notch_ad 포함). 화면 기록 권한 필요 |
| 릴리스 빌드 | `OUT_DIR=/tmp/x scripts/dmg.sh` | build/의 실행 중인 앱을 덮어쓰지 않음 |
| 경고 | `swift build 2>&1 \| grep -c warning:` | 0이어야 함 (debug·release) |
| 릴리스 공개 | `scripts/release.sh` (확인만) → `--yes` | DMG는 `OUT_DIR=$PWD/dist/release-<버전> scripts/dmg.sh`, 노트는 같은 폴더 `RELEASE_NOTES.md`(sha256 포함). DMG 안 경로·이메일 검사는 `grep -a`(`strings`는 놓침) |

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
- Music.app: 1.0.0부터 스크립트가 컴파일되지 않아 동작하지 않았음(`st` 예약어). 1.1.0에서 고침, 12/11 실제 재생으로 확인.
- Cover Flow 기록은 `.../history/history.json`과 커버 JPEG(최근 20곡)로 유지. 앱을 켜면 마지막 곡이 재생 전에도 "Now Playing" 자리에 보인다.
- `LyricsModel(sources:fetcher:historyDirectory:)`: 테스트는 가짜 소스·오프라인 fetcher·임시 폴더(또는 nil)를 넘긴다. 기본값은 실제 경로이니 테스트에서 빠뜨리지 말 것.
- 서명: 기본 ad-hoc. 다시 빌드할 때마다 자동화 권한을 다시 묻는다. 고정 인증서는 `SIGN_IDENTITY`.

## 하지 말 것 (이 Mac에서 사용자가 거절했거나 위험한 것)
- 실행 중인 앱 종료(`pkill`), `osascript`로 브라우저에 JS 실행, System Events 클릭, `log stream`, 스냅샷 외 화면 캡처.
- `scripts/build.sh`를 OUT_DIR 없이 실행: build/의 사용자가 쓰는 앱을 덮어쓴다.
