# web

대시보드 화면 (React + Vite). dashboard-api(`/api`)만 부른다.
운영(step4)에서는 빌드 결과(`dist/`)를 nginx가 정적 파일로 서빙하고, ALB가 `/api`는 dashboard-api로, 나머지는 web으로 나눈다.
컨테이너: step2는 node 이미지 하나에서 빌드하고 `vite preview`로 서빙(80번, `/api`는 `API_URL`로 프록시). step2.1부터 node 사용자(UID 1000)로 8080번에서 서빙한다 (`vite preview`가 시작할 때 쓰는 `node_modules/.vite-temp`만 node 소유). step2.3에서 node로 빌드 → nginx(`nginx.conf`)로 서빙하는 멀티 스테이지로 바꾼다 ([단계별 계획](../../docs/roadmap.md)).

## 화면: 한 화면에 전부 (클릭 없이)

![대시보드](../../docs/images/step1-alerts.png)

| 영역 | 내용 | API (주기) |
|---|---|---|
| 상단 바 | 한 줄 요약("센서 6개 중 위험 2개, 응답 지연 1개"), 상태별 개수, 그래프 기간(5 / 15 / 60분, 모든 그래프에 적용), 갱신 시각 | `/api/sensors` (3초) |
| 수집 경로 장애 띠 | 모든 센서가 60초 넘게 안 오면 (`summary.pipeline_down`) 확인 순서 안내 | 〃 |
| 센서 격자 | **행 = 랙, 열 = 측정 종류.** 칸마다 지금 값 · 상태 · 마지막 수신 + 그래프 | sensors + `/api/readings` (5초, 6개 한 번에) |
| 이상징후 | 최근 24시간 발생 · 악화 · 복구, 알림 보냄 / 생략, 건수 | `/api/anomalies` (10초) |

- **같은 열은 같은 y축**이라 랙끼리 바로 비교된다 (작은 그래프 여러 개를 같은 축으로 나란히 놓는 방식). 열 머리에 기준(경고 · 위험)을 적는다.
- **그래프 하나에 마우스를 올리면 6개 그래프가 같은 시각을 짚는다.** 각 칸에 그 시각의 값이 뜬다. 키보드는 그래프에 포커스 후 방향키.
- 상태는 색만으로 구분하지 않는다: 정상 ● 원, 경고 ▲ 삼각형, 위험 ◆ 마름모, 지연 ◑ 반원, 응답 없음 ⊘ 빗금 원 + 글자. 칸 위 테두리 색과 응답 없음 칸의 빗금도 같은 뜻.
- 그래프: 선 2px + 옅은 면, 15초 넘게 빈 구간은 선을 끊음(끊김이 보이게), 경고선은 항상 · 위험선은 값이 경고선을 넘었을 때만, 기준선 라벨이 붙으면 위아래로 벌림.
- 큰 화면(1181px 이상, 높이 760px 이상)은 스크롤 없이 한 화면, 그보다 작으면 이상징후가 아래로, 휴대폰은 랙 순서대로 한 줄씩.
- API가 실패해도 마지막 화면을 유지하고 "API 연결 실패, N초 전 값"을 보여준다.

### 색 · 글꼴

어두운 관제실 테마. 바탕은 검정이 아닌 철제 랙 같은 청회색, 데이터 선은 파랑 하나, 상태는 dataviz 상태 팔레트.

| 역할 | 값 | 바탕(#13212c) 대비 |
|---|---|---|
| 본문 글자 | `#e8eef2` | 14.0 : 1 |
| 보조 글자 | `#a3b3bf` | 7.6 : 1 |
| 흐린 글자 (축) | `#7d93a4` | 5.1 : 1 |
| 그래프 선 | `#3987e5` | dataviz 검증 통과 (명도 · 채도 · 대비) |
| 상태 | 정상 `#0ca30c`, 경고 `#fab219`, 지연 `#ec835a`, 위험 `#d03b3b` | 상태 글자는 같은 계열의 밝은 톤(7:1 이상) |

글꼴: IBM Plex Sans KR (Google Fonts, 못 받으면 시스템 글꼴). 숫자 열은 고정폭 숫자(tabular-nums).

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
