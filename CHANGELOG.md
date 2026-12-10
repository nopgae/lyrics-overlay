# Changelog

## 1.1.0 — 초안 (미출시)

### 추가
- **Cover Flow**: 이번 실행 중 들은 곡과 YouTube Music 다음 곡(최대 100곡)을 커버로 넘겨 본다.
  - 전체 가사 창 오른쪽 위 버튼: 가로 Cover Flow(위 커버, 아래 가사). 창이 넓으면 왼쪽 칸은 세로 Cover Flow.
  - 넘기기: 스크롤·드래그·화살표 키. 가운데 커버 클릭(또는 Return) = 그 곡 가사 보기, 더블클릭 = 그 곡 재생(YouTube Music).
  - "Now Playing" 버튼, 6초 동안 조작이 없으면 원래 곡으로 돌아감.
- **YouTube Music 다음 곡 커버 미리 받기**: 곡이 바뀌면 대기열을 읽어 544px 커버를 받아 둔다.
- **YouTube Music 자체 가사**: LRCLIB·NetEase에 없으면 YouTube Music 페이지의 가사 탭을 읽는다(싱크 없음, 줄 위치는 곡 길이로 추정).
- YouTube Music 웹 지원 브라우저에 Aside, ego 추가.

### 개선
- 저해상도 커버(400px 미만, YT Music.app은 120px)를 iTunes Search API의 1000px 커버로 바꾼다(곡 길이 ±3초 → 제목·아티스트 순으로 매칭).
- 같은 곡에서 커버가 늦게 바뀌어 들어와도 다시 읽는다(다음 곡에서 커버가 안 바뀌던 문제).

### 수정
- Chrome·Brave·Edge·Arc 등 Chromium 브라우저의 YouTube Music을 읽지 못하던 문제(AppleScript `execute javascript` 문법 오류, 1.0.0부터).
- YouTube Music이 곡을 끊김 없이 이어 재생할 때 재생 시간이 곡마다 0으로 돌아가지 않아 시간·가사 싱크가 틀어지고 가사 검색이 실패하던 문제.

### 개발
- `scripts/build.sh`, `scripts/dmg.sh`에 `OUT_DIR` (실행 중인 앱을 덮어쓰지 않고 다른 폴더로 빌드).
- 테스트 타깃 `LyricsOverlayTests`: 앱 코드 단위 테스트, YouTube Music 페이지 스크립트를 node + 가짜 페이지로 실행.

## 1.0.0 — 2026-11-13
- Swift 앱 첫 릴리스: 메뉴바·노래방 패널·전체 가사 창·노치 가사, Music/Spotify/YouTube Music 웹/시스템 Now Playing/로컬 파일.
