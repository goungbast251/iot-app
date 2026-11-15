# web

대시보드 화면 (React + Vite). dashboard-api(`/api`)만 부른다.
운영(step4)에서는 빌드 결과(`dist/`)를 nginx가 정적 파일로 서빙하고, ALB가 `/api`는 dashboard-api로, 나머지는 web으로 나눈다.
nginx 설정과 이미지는 step2에서 추가한다.

## 화면

| 영역 | 내용 | 부르는 API (주기) |
|---|---|---|
| 한 줄 요약 | "센서 6개 중 위험 1개, 응답 지연 1개" / "모두 정상" | `/api/sensors` (3초) |
| 수집 경로 장애 배너 | 모든 센서가 60초 넘게 안 오면 (`summary.pipeline_down`) | 〃 |
| 랙 패널 | 랙 정면처럼 랙별 세로 배치, 한 칸 = 센서 하나. 값, 상태, 끊김(마지막 수신) | 〃 |
| 그래프 | 누른 센서의 최근 5 / 15 / 60분 + 경고 · 위험 기준선. 마우스나 방향키로 값 확인, 표로 보기 | `/api/sensors/{id}/readings` (5초) |
| 이상징후 | 최근 24시간 발생 · 악화 · 복구, 알림 보냄 / 생략 | `/api/anomalies` (10초) |

- 상태는 색만으로 구분하지 않는다: 정상 ● 원, 경고 ▲ 삼각형, 위험 ◆ 마름모, 지연 ◑ 반원, 응답 없음 ⊘ 빗금 원 + 글자
- 상태 색은 dataviz 상태 팔레트(good `#0ca30c`, warning `#fab219`, serious `#ec835a`, critical `#d03b3b`), 글자는 대비가 충분한 진한 톤
- 그래프는 15초 넘게 빈 구간에서 선을 끊는다 (센서 끊김이 그래프에도 보이게)
- 위험선은 값이 경고선을 넘었을 때만 그린다 (평소 그래프가 납작해지지 않게)
- API 응답이 실패해도 마지막 화면을 유지하고, 위에 "연결 실패, 마지막 갱신 N초 전"을 표시한다
- 선택이 없으면 알림 중인 센서, 없으면 첫 랙의 온도 센서를 보여준다
- 글꼴: IBM Plex Sans KR (Google Fonts, 못 받으면 시스템 글꼴)

## Node.js 설치 (WSL, 처음 한 번)

12일에 설치한 도구에는 Node.js가 없다. Vite 8은 Node 20.19+ 또는 22.12+가 필요하고, Ubuntu apt의 nodejs는 너무 오래됐으므로 nvm으로 설치한다.

```bash
curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.40.3/install.sh | bash   # 최신 버전은 github.com/nvm-sh/nvm 참고
source ~/.bashrc
nvm install 22
node --version     # v22.x
```

## 실행

dashboard-api가 `:8000`에서 실행 중이어야 한다 (`../../local/README.md`).

```bash
cd services/web
npm install                  # 처음 한 번 (package-lock.json 기준)
npm run dev                  # http://localhost:5173  (코드 고치면 바로 반영)
```

개발 서버가 `/api` 요청을 `http://localhost:8000`으로 넘긴다 (`vite.config.js`). 다른 주소면 `API_URL=http://... npm run dev`.

배포용 빌드를 확인하려면:

```bash
npm run build                # dist/ 생성
npm run preview              # http://localhost:4173
```
