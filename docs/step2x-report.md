# step2.x 결과 보고서: step2 이미지 개선

| 항목 | 내용 |
|---|---|
| 프로젝트 | 데이터센터 IoT 센서 모니터링 시스템 (최종 목표: AWS EKS Auto Mode) |
| 단계 | step2.1 비루트 실행 → step2.2 빌드 속도 → step2.3 이미지 크기 → step2.4 Compose |
| 기준선 | `:step2` 이미지 5개 (레포 커밋 `87293bb`, 가장 기본 형태, root 실행) |
| 저장소 | `goungbast251/iot-app` (main) |
| 따라 하기 | [step2.x 실행 안내서](step2x-runbook.md) |

| 단계 | 결과 | 날짜 |
|---|---|---|
| step2.1 | 우리 이미지 5개 모두 비루트 (Python 4개 UID 10001, web UID 1000), healthy, 자동 검증 16/16, 자동 테스트 71개 통과 | 2026-11-16 |
| step2.2 | 소스 한 줄 고친 재빌드 51.2초 → 3.2초 (-94%), 부품 목록 바꾼 재빌드 49.7초 → 36.4초 (-27%) (이미지 5개 합계, 작업 환경). 설치 단계 `CACHED`, 자동 검증 16/16 | 2026-11-16 |
| step2.3 | (3개 기준) 이미지 크기 1.68/1.73/1.73GB → 136/184/19.8MB (-93%, 3개 합계), 처음 빌드 62.3 → 34.1초, 자동 검증 16/16. 자세히는 [step2.3 안내서](step2.3-runbook.md) · [요약](step2.3-summary.md) | 2026-11-17 |
| step2.4 | `compose.yaml` 하나로 띄우기 · 지우기 각 명령 1개 (`docker run` 방식 11개), 앱 3개 healthy, 자동 검증 16/16 | 2026-11-17 |

---

## 1. step2.1 root가 아닌 사용자로 실행

### 1.1 요약

- step2 이미지 5개는 모두 `USER`가 비어 있어 **root(UID 0)** 로 실행됐다.
- step2.1에서 Python 이미지 4개는 전용 사용자 `app`(**UID 10001**), web은 node 이미지 기본 사용자 `node`(**UID 1000**)로 바꿨다. `USER`는 숫자로 적었다 (Kubernetes `runAsNonRoot` 판단용).
- 앱 파일은 root 소유로 남겨 실행 사용자는 **읽기만** 한다. 실행 중 써야 하는 폴더 2곳만 실행 사용자 것으로 만들었다.
- web은 비루트가 80번 포트를 열 수 없으므로 **컨테이너 포트 80 → 8080**. 브라우저 주소(`localhost:8080`)는 그대로.
- 기능 · 결과는 step2와 같다: 상태 healthy, 시나리오 자동 검증 **16/16**, 자동 테스트 **71개** 통과.

### 1.2 실행 사용자 확인 결과 (적용 전 · 후)

확인 방법: 같은 컴퓨터에서 `IMAGE_TAG=step2 bash docker/up.sh`(적용 전)와 `bash docker/up.sh`(적용 후)로 각각 띄운 뒤 `bash docker/check-users.sh`.
스크립트는 컨테이너마다 `docker inspect --format '{{.Config.User}}'`(설정 사용자), `docker exec <이름> id`(exec 사용자), `/proc/1/status`의 Uid(1번 프로세스, 주 프로그램이 실제로 도는 사용자)를 모은다.
simulator는 `up.sh`가 띄우지 않으므로 따로 띄워 같은 방법으로 확인했다.

**우리 이미지 (고친 것)**

| 컨테이너 | 이미지 | 적용 전 (`:step2`) 설정 / exec / 1번 프로세스 | 적용 후 (`:step2.1`) 설정 / exec / 1번 프로세스 |
|---|---|---|---|
| tools | iot-local | (비어 있음) / root(0) / 0 | **10001 / app(10001) / 10001** |
| bridge | iot-local | (비어 있음) / root(0) / 0 | **10001 / app(10001) / 10001** |
| sensor-worker | iot-sensor-worker | (비어 있음) / root(0) / 0 | **10001 / app(10001) / 10001** |
| dashboard-api | iot-dashboard-api | (비어 있음) / root(0) / 0 | **10001 / app(10001) / 10001** |
| web | iot-web | (비어 있음) / root(0) / 0 | **1000 / node(1000) / 1000** |
| simulator | iot-simulator | (비어 있음) / root(0) / 0 | **10001 / app(10001) / 10001** |

**공개 이미지 (고치지 않음, 기록만)**

| 컨테이너 | 이미지 | 설정 / exec / 1번 프로세스 | 비고 |
|---|---|---|---|
| mosquitto | eclipse-mosquitto:2.0.20 | (비어 있음) / root(0) / **1883** | root로 시작해 스스로 `mosquitto`(1883) 사용자로 바꾼다. 실제 일하는 프로세스는 비루트 |
| dynamodb | amazon/dynamodb-local:2.5.4 | dynamodblocal / dynamodblocal(1000) / 1000 | 이미지가 비루트 |
| elasticmq | softwaremill/elasticmq-native:1.6.11 | 1001:0 / demiourgos728(1001) / 1001 | 이미지가 비루트 (그룹은 0) |
| moto | motoserver/moto:5.1.4 | (비어 있음) / root(0) / 0 | **root로 실행.** 로컬 연습용 AWS 대체물이며 step3부터 실제 AWS로 바뀌어 쓰지 않는다 |

![적용 전](images/runbook2x/u-before.png)
![적용 후](images/runbook2x/u-users.png)

### 1.3 root가 아니어서 막히는 것

| 확인 | 결과 |
|---|---|
| `docker exec bridge touch /app/test.txt` (적용 전) | 만들어짐 (root) |
| `docker exec <우리 컨테이너 6개> touch /app/test.txt` (적용 후) | 6개 모두 `touch: cannot touch '/app/test.txt': Permission denied` |
| 브리지 기록 파일 (TC-04 실행 후) | `/app/out/iot-rule-errors.jsonl`, 소유자 `app app` → 허락된 폴더에만 쓴다 |

![쓰기 막힘](images/runbook2x/u-deny.png)

### 1.4 바꾼 것

| 파일 | 변경 |
|---|---|
| `local/Dockerfile` | `useradd --uid 10001 ... app`, `/app/out` 만들고 `chown 10001:10001`, `USER 10001` |
| `simulator/Dockerfile` | 같음 (`/app/out`은 `--publisher file`을 고를 때 쓰는 폴더) |
| `services/sensor-worker/Dockerfile` | `useradd`, `USER 10001` |
| `services/dashboard-api/Dockerfile` | `useradd`, `USER 10001` |
| `services/web/Dockerfile` | `EXPOSE 8080`, HEALTHCHECK 주소 `:8080`, `node_modules/.vite-temp` 만들고 `chown 1000:1000`, `USER 1000`, `vite preview --port 8080` |
| `docker/build.sh` | 태그 변수 `TAG` (기본 `step2.1`) |
| `docker/up.sh` | 기본 `IMAGE_TAG=step2.1`, web `-p 8080:8080` (`IMAGE_TAG=step2`면 예전처럼 `8080:80`) |
| `docker/push.sh` | 단계 변수 `STAGE` (기본 `step2.1`), 태그 `<단계>` · `<단계>-<커밋>` |
| `docker/check-users.sh` | 새로 만듦. 1.2의 표를 만드는 스크립트 |

바꾸지 않은 것: 앱 코드, `docs/step2-runbook.md`(step2 기준 문서), 명령 순서 · 캐시(step2.2), 바탕 이미지 · 멀티 스테이지 · `.dockerignore`(step2.3), compose(step2.4).

### 1.5 진행 중 발견한 것

| 발견 | 원인 | 처리 |
|---|---|---|
| web이 시작하자마자 꺼짐: `EACCES: permission denied, open '/app/node_modules/.vite-temp/vite.config.js.timestamp-....mjs'` | `vite preview`도 시작할 때 `vite.config.js`를 변환해 `node_modules/.vite-temp`에 임시 파일로 쓴다. `/app`은 root 소유라 node 사용자가 못 씀 | 이 폴더 하나만 미리 만들어 `chown 1000:1000`. 다시 만든 뒤 healthy, `localhost:8080` 200, `/api` 프록시 200 |
| 브리지가 쓰는 `/app/out` | step2에서는 실행 중 root가 만들던 폴더 | 이미지에 미리 만들어 `chown 10001:10001`. TC-04 실행 후 `app` 소유 파일 생성 확인 |
| mosquitto의 exec 사용자는 root인데 1번 프로세스는 1883 | `docker exec id`만으로는 실제 실행 사용자를 알 수 없다 | 확인 스크립트에 `/proc/1/status`의 Uid 열을 추가 |
| Python이 `__pycache__`를 못 씀 | `/app`이 읽기 전용 | 영향 없음 (Python은 조용히 건너뛴다). 시작 시간 차이는 느껴지지 않음 |

### 1.6 크기와 빌드

사용자 만들기 층(약 70KB)과 폴더 층(약 12KB)만 늘었다. 크기 줄이기는 step2.3에서 한다.

| 이미지 | `:step2` (바이트) | `:step2.1` (바이트) | 차이 |
|---|---|---|---|
| iot-local | 1,709,337,603 | 1,709,424,479 | +86.9KB |
| iot-sensor-worker | 1,717,183,668 | 1,717,256,289 | +72.6KB |
| iot-dashboard-api | 1,793,983,853 | 1,794,058,324 | +74.5KB |
| iot-simulator | 1,623,710,184 | 1,623,796,768 | +86.6KB |
| iot-web | 1,791,751,143 | 1,791,768,181 | +17.0KB |

(Claude 작업 환경에서 측정. 작업 환경용 인증서 층이 바탕 이미지에 조금 더해져 있어 노트북 값과 약간 다를 수 있다. 빌드 시간 비교는 step2.2에서 `docker/measure.sh`로 같은 컴퓨터에서 잰다.)

### 1.7 검증

| 확인 | 결과 |
|---|---|
| 자동 테스트 `docker run --rm -v "$PWD":/src:ro -w /src python:3.12 bash docker/test.sh` | local 8 · simulator 28 · sensor-worker 24 · dashboard-api 11 = **71 통과** |
| `docker ps` | web · dashboard-api · sensor-worker **(healthy)**, web `0.0.0.0:8080->8080/tcp` |
| 화면 `http://localhost:8080` | 센서 6개 모두 정상, 그래프 갱신 |
| 시나리오 자동 검증 `python -m sim.verify` (`iot-simulator:step2.1`) | **16개 중 16개 통과** (약 3분 16초, step2와 같음) |
| 비교 실행 `IMAGE_TAG=step2 bash docker/up.sh` | step2 이미지도 그대로 뜸 (web 200), 적용 전 표 수집에 사용 |

![대시보드](images/runbook2x/u-web.png)
![자동 검증](images/runbook2x/u-verify.png)

### 1.8 다음 단계와의 연결

- step3 · 4 Kubernetes에서는 Pod에 `securityContext.runAsNonRoot: true`를 둔다. 이미지에 숫자 `USER`가 있으므로 `runAsUser`를 따로 적지 않아도 통과한다.
- web은 step2.3에서 nginx(`nginxinc/nginx-unprivileged`, UID 101, 8080)로 바뀌며 Vite 미리보기와 `.vite-temp` 처리는 사라진다. 컨테이너 포트 8080은 그대로라 `up.sh`는 바뀌지 않는다.
- 쓰기 폴더가 2곳으로 정리됐으므로, 나중에 `readOnlyRootFilesystem`을 켜려면 이 폴더(와 필요하면 `/tmp`)만 `emptyDir`로 붙이면 된다 (그때 확인).

---

## 2. step2.2 이미지 빌드 속도 최적화

### 2.1 요약

- step2.1까지는 `소스 전체 COPY` → `pip install`(web은 `npm ci`) 순서라 **코드 한 줄만 고쳐도 부품 설치를 처음부터** 다시 했다.
- ① **명령 순서**: 부품 목록 파일만 먼저 복사 → 설치 → 소스 복사. 바뀔 일이 없는 `useradd` · 폴더 만들기는 맨 위로.
- ② **빌드 캐시 마운트**: 설치 줄에 `RUN --mount=type=cache,target=/root/.cache/pip`(npm은 `/root/.npm`).
- 결과 (이미지 5개 합계, 3회 중앙값): **소스 한 줄 고친 재빌드 51.2초 → 3.2초 (-94%)**, **부품 목록 바꾼 재빌드 49.7초 → 36.4초 (-27%)**. 처음 빌드 · 변경 없음은 거의 같다.
- 소스만 바꾼 재빌드에서 `pip install` · `npm ci` 단계가 **`CACHED`**. 부품 목록을 바꾼 재빌드에서 pip는 부품 파일을 **하나도 내려받지 않았다** (dashboard-api 56개 모두 보관함에서).
- 덤: 내려받기 보관함이 이미지 밖으로 나가 이미지가 조금 작아졌다 (dashboard-api 1.79GB → 1.73GB).
- 기능은 그대로: 비루트 유지, healthy, 자동 검증 **16/16**, 자동 테스트 **71개** 통과.

### 2.2 측정 방법

| 항목 | 내용 |
|---|---|
| 스크립트 | `docker/measure.sh [레포 폴더] [이름]`. 이미지마다 (a) → (b) → (c) → (d) 순서로 빌드하고 `date`로 앞뒤 시각을 재서 뺀다 |
| (a) 처음 | `docker builder prune -af`로 빌드 캐시(캐시 마운트 포함)를 모두 지운 뒤 빌드. 바탕 이미지는 미리 받아 둔 것을 쓴다 (내려받기 시간 제외) |
| (b) 변경 없음 | 그대로 다시 빌드 |
| (c) 소스 한 줄 | 소스 파일 끝에 주석 한 줄 추가 (`rule_bridge.py`, worker · api `app/main.py`, `sim/__main__.py`, web `src/App.jsx`) |
| (d) 부품 목록 | 부품 목록 파일 끝에 주석 한 줄 추가 (web은 `package.json`의 `version` 값). Docker는 파일 내용이 바뀌었는지만 보므로 부품을 실제로 추가한 것과 같게 취급한다 |
| 비교 대상 | **전** = step2.1 Dockerfile (커밋 `93506dc`), **①** = 명령 순서만 (커밋 `8f927b7`), **①+②** = 명령 순서 + 캐시 마운트 (커밋 `2195871`, 지금 main). `git worktree`로 옆 폴더에 꺼내 같은 스크립트로 잼 |
| 횟수 | 경우마다 **3회**(전 · ① · ①+② 번갈아), 표는 중앙값 |
| 컴퓨터 | Claude 작업 환경 (Linux, CPU 2개, 메모리 7GB, Docker Engine 29.9.3, BuildKit), 2026-11-16 16:10 ~ 16:40 |

> 작업 환경은 PyPI · npm 내려받기가 빠르다. 노트북(WSL 2)에서는 내려받기가 느린 만큼 (a) · (d)가 더 오래 걸리고 ②의 효과가 더 커진다. 노트북에서 다시 재는 방법은 [안내서 2.4 ~ 2.5](step2x-runbook.md#24-개선-전-빌드-시간-재기).

### 2.3 개선 전후 빌드 시간 비교표

단위: 초 (3회 중앙값). 굵은 글씨는 개선 전보다 확실히 짧아진 칸.

| 이미지 | (a) 처음<br>전 / ① / ①+② | (b) 변경 없음<br>전 / ① / ①+② | (c) 소스 한 줄<br>전 / ① / ①+② | (d) 부품 목록<br>전 / ① / ①+② |
|---|---|---|---|---|
| iot-local | 18.2 / 17.8 / 17.2 | 0.3 / 0.3 / 0.4 | 10.1 / **0.5** / **0.5** | 9.5 / 9.0 / **7.1** |
| iot-sensor-worker | 19.1 / 18.8 / 18.5 | 0.3 / 0.3 / 0.3 | 10.4 / **0.5** / **0.5** | 11.3 / 10.2 / **7.4** |
| iot-dashboard-api | 26.4 / 26.5 / 23.6 | 0.3 / 0.3 / 0.3 | 17.9 / **0.5** / **0.5** | 16.4 / 18.3 / **11.4** |
| iot-simulator | 13.5 / 13.5 / 13.4 | 0.3 / 0.3 / 0.3 | 4.8 / **0.4** / **0.4** | 4.5 / 4.9 / **3.2** |
| iot-web | 16.3 / 16.7 / 15.2 | 0.3 / 0.5 / 0.4 | 8.0 / **1.3** / **1.3** | 8.0 / 8.5 / **7.3** |
| **합계** | 93.5 / 93.3 / 87.9 | 1.5 / 1.7 / 1.7 | **51.2 / 3.2 / 3.2 (-94%)** | **49.7 / 50.9 / 36.4 (-27%)** |

읽는 법:

| 경우 | 결과 | 이유 |
|---|---|---|
| (a) 처음 | 거의 같음 | 캐시가 없으니 모든 줄을 실행한다. ①+②가 조금 짧은 것은 pip · npm 보관함을 이미지 층으로 저장하지 않아서(층이 작아 저장이 빠름) |
| (b) 변경 없음 | 모두 0.3 ~ 0.5초 | 모든 줄 `CACHED`. step2.1도 이미 빨랐다 |
| (c) 소스 한 줄 | **①부터 0.4 ~ 1.3초** | 설치 줄이 소스 복사보다 위로 가서 `CACHED`. 다시 하는 것은 마지막 `COPY`(web은 `COPY` + `npm run build`)뿐. ②는 (c)에 영향 없음 |
| (d) 부품 목록 | **①만으로는 그대로, ②에서 -27%** | 목록이 바뀌면 설치 줄은 다시 해야 한다(①로 못 막음). ②가 있으면 내려받은 부품 파일을 보관함에서 꺼내 쓴다. 남은 시간은 설치(압축 풀기 · 복사)와 층 저장 |

확인용 1회 측정(①+②, 16:51, 위 표와 별도)도 같은 경향이었다: (c) 0.5 · 0.5 · 0.5 · 0.5 · 1.6초, (d) 5.8 · 6.5 · 11.3 · 3.5 · 6.4초.

![개선 전 측정](images/runbook2x/s-measure-before.png)
![개선 후 측정](images/runbook2x/s-measure-after.png)

### 2.4 소스만 바꾼 재빌드에서 재사용된 단계

(c) 빌드 기록(`--progress=plain`)의 줄별 결과. `CACHED` = 저장해 둔 결과를 다시 씀, `다시` = 실행함. FROM은 빼고 셌다.

| 이미지 | 전 (step2.1) | ①+② (step2.2) |
|---|---|---|
| iot-local | **1/6**: WORKDIR만 CACHED. `COPY local/` → `COPY thresholds.json` → `pip install` → `useradd` → `mkdir /app/out` 다시 | **6/7**: WORKDIR · useradd · mkdir · `COPY requirements-bridge.txt` · `pip install` · `COPY thresholds.json` CACHED, `COPY local/`만 다시 |
| iot-sensor-worker | **1/5**: `COPY 소스` · `COPY schema` · `pip install` · `useradd` 다시 | **5/6**: `COPY requirements.txt` · `pip install` · `COPY schema` 등 CACHED, `COPY 소스`만 다시 |
| iot-dashboard-api | **1/4**: `COPY 소스` · `pip install` · `useradd` 다시 | **4/5**: `COPY requirements.txt` · `pip install` 등 CACHED, `COPY 소스`만 다시 |
| iot-simulator | **1/5**: `COPY 소스` · `pip install` · `useradd` · `mkdir` 다시 | **5/6**: `pip install` 등 CACHED, `COPY 소스`만 다시 |
| iot-web | **1/4**: `COPY 소스` · `npm ci && npm run build` · `mkdir .vite-temp` 다시 | **4/6**: `COPY package*.json` · `npm ci` · `mkdir .vite-temp` CACHED, `COPY 소스` · `npm run build` 다시 |

dashboard-api 기록 원문 (전 → 후):

![개선 전 (c) 기록](images/runbook2x/s-cached-before.png)
![개선 후 (c) 기록](images/runbook2x/s-cached-after.png)

개선 전에는 (c)에서 `pip install` 줄이 10.9초, 그 결과 층 저장이 4.2초 걸렸다. 개선 후에는 마지막 `COPY` 0.1초, 저장 0.1초.

### 2.5 부품 목록을 바꾼 재빌드에서 내려받기

(d) 빌드 기록에서 pip가 인터넷에서 받은 파일(`Downloading`)과 보관함에서 꺼낸 파일(`Using cached`) 수:

| 이미지 | ① (캐시 마운트 없음) 내려받음 / 보관함 | ①+② 내려받음 / 보관함 |
|---|---|---|
| iot-local | 16 / 0 | **0 / 16** |
| iot-sensor-worker | 28 / 0 | **0 / 28** |
| iot-dashboard-api | 56 / 0 | **0 / 56** |
| iot-simulator | 4 / 0 | **0 / 4** |
| iot-web (`npm ci`) | 2.8초 | **1.5초** (npm 보관함 사용) |

![pip 보관함](images/runbook2x/s-pipcache.png)

### 2.6 바꾼 것

| 파일 | 변경 |
|---|---|
| `local/Dockerfile` | useradd · `/app/out`을 위로, `COPY local/requirements-bridge.txt` → `pip install`(캐시 마운트) → `COPY thresholds.json` → `COPY local/` |
| `local/requirements-bridge.txt` | 새로 만듦. step2.1 Dockerfile 안에 적혀 있던 `boto3>=1.34`, `paho-mqtt>=2.1,<3`을 파일로 (moto 제외는 그대로) |
| `services/sensor-worker/Dockerfile` | ENV · EXPOSE · useradd를 위로, `COPY requirements.txt` → `pip install`(캐시 마운트) → `COPY schema/` → `COPY 소스` |
| `services/dashboard-api/Dockerfile` | 같은 방식 |
| `simulator/Dockerfile` | 같은 방식 (`/app/out`도 위로) |
| `services/web/Dockerfile` | `COPY package.json package-lock.json` → `npm ci`(캐시 마운트 `/root/.npm`) → `mkdir .vite-temp` → `COPY 소스` → `npm run build` |
| `docker/measure.sh` | 새로 만듦 (2.2의 측정 방법) |
| `docker/build.sh` · `up.sh` · `push.sh` | 기본 태그 `step2.2` |

바꾸지 않은 것: 앱 코드, 바탕 이미지 · 한 단계 구조 · `.dockerignore`(step2.3), compose(step2.4). 실행 사용자(`USER 10001` / `USER 1000`)는 그대로이고 줄 위치만 옮겼다.

### 2.7 진행 중 발견한 것

| 발견 | 원인 | 처리 |
|---|---|---|
| 캐시 마운트를 쓰면 빌드 기록이 `[4/6]` 대신 `[stage-0 4/6]` | `--mount`를 쓰면 BuildKit이 단계 이름(`stage-0`)을 붙인다 | `measure.sh`의 CACHED 세기가 두 모양을 모두 읽게 고침. 안내서에 한 줄 설명 |
| `iot-local`은 설치 목록이 Dockerfile 안에 있었다 | step2에서 moto를 빼려고 `pip install "boto3..." "paho-mqtt..."`로 적었다 | 목록 파일 `requirements-bridge.txt`로 뺌. 이게 있어야 "목록만 먼저 복사"가 된다 |
| 이미지가 조금 작아짐 | step2.1까지는 pip · npm이 내려받은 파일 보관함이 설치 층 안에 남았다 (`/root/.cache/pip` 33MB, `/root/.npm` 28MB). 캐시 마운트는 이미지 밖이다 | 2.8 표에 기록. 크기 줄이기 본 작업은 step2.3 |
| ① 단독으로 (d)는 오히려 조금 느린 칸이 있다 (dashboard-api 16.4 → 18.3) | 같은 일을 하므로 차이는 내려받기 속도의 흔들림 범위 (3회 값 16.7 ~ 19.1) | 그대로 기록. ①은 (c)를 위한 것 |

### 2.8 크기 (덤)

| 이미지 | `:step2.1` (바이트) | `:step2.2` (바이트) | 차이 | 설치 층 (`docker history`) |
|---|---|---|---|---|
| iot-local | 1,709,419,748 | 1,672,313,787 | -37.1MB | |
| iot-sensor-worker | 1,717,251,717 | 1,677,099,548 | -40.2MB | |
| iot-dashboard-api | 1,794,052,920 | 1,729,474,561 | -64.6MB | pip 층 126MB → 92MB |
| iot-simulator | 1,623,792,327 | 1,621,584,154 | -2.2MB | (부품 4개뿐) |
| iot-web | 1,791,764,009 | 1,734,446,355 | -57.3MB | npm ci 층 108MB → 79MB |

(`docker image inspect --format '{{.Size}}'` 값, 작업 환경. 숫자는 `docker images`에 나오는 크기와 같은 기준이다.)

### 2.9 검증

| 확인 | 결과 |
|---|---|
| `bash docker/build.sh` | `:step2.2` 5개 (1.62 ~ 1.73GB) |
| `docker ps` | web · dashboard-api · sensor-worker **(healthy)**, web `0.0.0.0:8080->8080/tcp` |
| `bash docker/check-users.sh` | 우리 이미지 그대로 비루트: Python `app(10001)`, web `node(1000)`, 1번 프로세스도 같음 |
| 화면 `http://localhost:8080` | 센서 6개 모두 정상, 그래프 갱신 |
| 시나리오 자동 검증 `python -m sim.verify` (`iot-simulator:step2.2`) | **16개 중 16개 통과** |
| 자동 테스트 `bash docker/test.sh` | local 8 · simulator 28 · sensor-worker 24 · dashboard-api 11 = **71 통과** |

![컨테이너](images/runbook2x/s-ps.png)
![대시보드](images/runbook2x/s-web.png)
![자동 검증](images/runbook2x/s-verify.png)

### 2.10 다음 단계와의 연결

- step2.3 멀티 스테이지에서도 순서는 그대로 쓴다: 1단계에서 `COPY requirements.txt` → `pip install`(캐시 마운트) → 2단계로 가상환경만 복사.
- `.dockerignore`를 넓히면(2.3) 소스 `COPY`에 테스트 · 문서가 빠져, 문서만 고쳤을 때도 `COPY`가 `CACHED`가 된다.
- step3 이후 이미지를 다른 컴퓨터(EC2 등)에서 빌드하면 캐시 마운트 보관함은 그 컴퓨터에 새로 생긴다. 이미지에는 들어가지 않으므로 레지스트리 push 크기에는 영향 없다.

## 3. step2.3 이미지 크기 최적화

> 11/17에 서비스 이미지 3개 기준으로 정리했다. 측정값 · 비교표는 [step2.3 안내서](step2.3-runbook.md)와 [step2.3 요약](step2.3-summary.md)에 있다.

## 4. step2.4 Compose로 APP · DB 함께 실행

따라 하기 · `compose.yaml` 줄별 설명은 [step2.4 안내서](step2.4-runbook.md) (커밋 `cbc0135`), 컨테이너별 변화는 [step2.4 요약](step2.4-summary.md).

### 4.1 요약

| 항목 | 결과 (작업 환경, 2026-11-17, Docker 29.9 · Compose 5.7) |
|---|---|
| 띄우기 | `docker compose up -d --build --wait` 1개, 빌드 캐시가 있을 때 약 20 ~ 40초 |
| 순서 | init `Exited (0)` → bridge · sensor-worker · dashboard-api `Started` → dashboard-api `Healthy` → web `Started` |
| 상태 | 앱 3개 `(healthy)` (`:step2.4`), init `Exited (0)`, 나머지 `Up` |
| 실행 사용자 | sensor-worker · dashboard-api 10001, web 101 (step2.1 ~ 2.3 그대로) |
| 화면 · `/api` | `/` 200, `/api/sensors` 200 (nginx → `dashboard-api:8000`, Compose 네트워크 DNS) |
| 자동 검증 | `docker compose run --rm simulator python -m sim.verify` → 16/16 (3분 17초) |
| 레지스트리 이미지로 | `IMAGE_PREFIX=<레지스트리>/ docker compose pull` → `up -d --no-build --wait` → healthy (연습 레지스트리로 확인) |
| 지우기 | `docker compose down` 1개 (컨테이너 9개 + 네트워크) |

### 4.2 step2 `docker run` 방식과 명령 수 비교

| 하는 일 | step2 ~ 2.3 | step2.4 |
|---|---|---|
| 띄우기 | 네트워크 1 + `run` 9 + 초기화 `exec` 1 = 11개 (`up.sh`) | 1개 |
| 순서 맞추기 | 명령 순서 + `sleep 3` + 반복 루프 | `depends_on` (`service_started` · `service_completed_successfully` · `service_healthy`) |
| 지우기 | `rm -f` 10 + 네트워크 1 = 11개 (`down.sh`) | 1개 |
| 설정이 있는 곳 | `up.sh` · `down.sh` · `build.sh` | `compose.yaml` |

### 4.3 바꾼 것 · 바꾸지 않은 것

- 새로: `compose.yaml` (레포 맨 위), `docs/step2.4-runbook.md`
- 바꾸지 않음: Dockerfile 3개 · `.dockerignore` (그래서 `:step2.4` 이미지 내용 · 크기는 step2.3과 같음), `docker/env.docker`, `docker/*.sh`
- 도구 이미지(`iot-local` · `iot-simulator`)는 `:step2` 그대로 (11/17 결정)

### 4.4 진행 중 발견한 것

- 공개 이미지 4개에 HEALTHCHECK가 없어 "켜짐"과 "요청 받을 수 있음" 사이에 틈이 있다 → init 안에 다시 하기(2초 간격 최대 30번)를 남겼다.
- `docker compose run`으로 띄운 컨테이너는 `down`(`--profile sim`, `--remove-orphans` 포함)이 지우지 않는다 → 남아 있으면 네트워크가 안 지워짐 (`Resource is still in use`). 안내서 P6.
- `docker compose run simulator`는 `depends_on`을 따라 init도 한 번 더 돌린다. init은 여러 번 해도 안전하다.
