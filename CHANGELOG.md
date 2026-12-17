# Changelog

## 1.1.1 — 2026-12-17

### 수정
- 영어 곡에 엉뚱한 중국어 가사가 뜨거나(예: "Percocets"), 가사가 있는 곡이 "No lyrics found"로 뜨던 문제(예: Doja Cat "Kiss Me More").
  - 원인: NetEase가 남기는 쿠키를 다시 보내면 NetEase 검색이 질문과 상관없는 인기 곡을 돌려준다. 가사 요청이 쿠키를 저장하지 않게 했다.
  - NetEase 결과는 곡 길이(±3초)에 더해 제목도 맞아야 쓴다. 별칭·번역 제목도 제목으로 본다(예: "Event Horizon" = 사건의 지평선). 같은 아티스트 곡을 커버보다 먼저 고르고, 반주(Inst·伴奏) 버전은 건너뛴다.
  - 1.1.0 이하에서 캐시에 저장된 NetEase 가사는 한 번 다시 검색한다(다른 곡 가사가 저장돼 있을 수 있어서).
- LRCLIB가 곡을 "가사 없음(instrumental)"으로 표시해 둔 경우에도 "… (feat. X)"·"아티스트 - 제목"으로 올라온 가사를 찾는다(LRCLIB 자유 검색 1회, 제목·길이·아티스트 확인은 NetEase와 같음). 예: Kiss Me More는 이제 LRCLIB 싱크 가사.
- YouTube 업로드처럼 제목이 "아티스트 - 제목"이고 올린 사람이 아티스트로 나오는 곡도 찾는다(제목 앞부분을 아티스트로 떼어 한 번 더 검색, "- Remastered 2009"·"- Live …" 같은 버전 표기는 떼지 않음).
- 싱크 없는 가사(YouTube Music 페이지 가사, LRCLIB 일반 텍스트)는 캐시에 있어도 앱을 켤 때마다 한 번 싱크 가사를 다시 찾는다. 찾으면 바꾸고, 없거나 오프라인이면 저장된 것을 그대로 쓴다. 이전에는 한 번 저장되면 계속 싱크 없는 가사가 나왔다.

### 개발
- 릴리스 빌드에서 디버그 정보를 지운다(`strip -S -x`). 1.1.0까지는 실행 파일에 빌드한 컴퓨터의 폴더 경로가 남아 있었다. 앱 실행 파일 2.1MB → 0.9MB.

## 1.1.0 — 2026-12-15

### 추가
- **Cover Flow**: 최근 들은 곡과 YouTube Music 다음 곡(최대 100곡)을 커버로 넘겨 본다.
  - 전체 가사 창 오른쪽 위 버튼: 가로 Cover Flow(위 커버, 아래 가사). 창이 넓으면 왼쪽 칸은 세로 Cover Flow.
  - 넘기기: 스크롤·드래그·화살표 키. 가운데 커버 클릭(또는 Return) = 그 곡 가사 보기, 더블클릭 = 그 곡 재생(YouTube Music).
  - "Now Playing" 버튼, 6초 동안 조작이 없으면 원래 곡으로 돌아감.
- Cover Flow의 들은 곡(최근 20곡)과 커버를 앱을 다시 켜도 유지(`~/Library/Caches/com.nopgae.lyrics-overlay/history`).
- YouTube Music 광고 중에는 메뉴바·노래방 패널·노치에 "Ad playing" 표시.
- **YouTube Music 다음 곡 커버 미리 받기**: 곡이 바뀌면 대기열을 읽어 544px 커버를 받아 둔다.
- **YouTube Music 자체 가사**: LRCLIB·NetEase에 없으면 YouTube Music 페이지의 가사 탭을 읽는다(싱크 없음, 줄 위치는 곡 길이로 추정).
- YouTube Music 웹 지원 브라우저에 Aside, ego 추가.

### 개선
- 저해상도 커버(400px 미만, YT Music.app은 120px)를 iTunes Search API의 1000px 커버로 바꾼다(곡 길이 ±3초 → 제목·아티스트 순으로 매칭).
- 같은 곡에서 커버가 늦게 바뀌어 들어와도 다시 읽는다(다음 곡에서 커버가 안 바뀌던 문제).

### 수정
- 같은 제목·아티스트의 길이가 다른 곡(라디오 에디트/앨범 버전)에 다른 쪽 가사가 캐시에서 나오던 문제: 가사 캐시에 곡 길이를 함께 저장하고 ±3초 안에서만 사용(1.0 캐시 파일은 그대로 읽음).
- Music.app을 읽지 못하던 문제: AppleScript 변수 이름 `st`가 Music 사전의 예약어와 겹쳐 스크립트가 컴파일되지 않았다(1.0.0부터).
- YouTube Music 광고가 곡으로 기록·가사 검색되던 문제: 광고 중에는 지금 곡을 멈춘 상태로 유지(광고 감지 셀렉터는 실제 페이지에서 미검증).
- YouTube Music 페이지 가사를 읽는 동안 곡이 바뀌면 다음 곡 가사가 이전 곡으로 저장될 수 있던 문제, 가사 탭을 읽은 뒤 원래 보던 탭(관련 항목 등)으로 돌려놓기.
- YouTube Music 대기열에 숨은 뮤직비디오판이 섞여 같은 곡이 두 번 나오고 더블클릭이 영상판을 틀 수 있던 문제, 화면 밖 대기열 곡의 커버가 비던 문제(실제 페이지에서 확인).
- 광고 중 플레이어가 사라지면 "Ad playing"이 계속 남던 문제. 다시 켠 뒤 아무것도 안 들을 때 마지막 곡 아래 표시를 "Now Playing" 대신 "Last Played"로.
- Chrome·Brave·Edge·Arc 등 Chromium 브라우저의 YouTube Music을 읽지 못하던 문제(AppleScript `execute javascript` 문법 오류, 1.0.0부터).
- YouTube Music이 곡을 끊김 없이 이어 재생할 때 재생 시간이 곡마다 0으로 돌아가지 않아 시간·가사 싱크가 틀어지고 가사 검색이 실패하던 문제.

### 개발
- `scripts/build.sh`, `scripts/dmg.sh`에 `OUT_DIR` (실행 중인 앱을 덮어쓰지 않고 다른 폴더로 빌드).
- 테스트 타깃 `LyricsOverlayTests`: 앱 코드 단위 테스트, YouTube Music 페이지 스크립트를 node + 가짜 페이지로 실행, 설치된 플레이어·브라우저마다 AppleScript를 실제 사전으로 컴파일, 로컬 파일(무음 WAV + .lrc), 노치 표시 조건.

## 1.0.0 — 2026-11-13
- Swift 앱 첫 릴리스: 메뉴바·노래방 패널·전체 가사 창·노치 가사, Music/Spotify/YouTube Music 웹/시스템 Now Playing/로컬 파일.
