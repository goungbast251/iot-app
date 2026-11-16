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
| step2.2 | | |
| step2.3 | | |
| step2.4 | | |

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

(step2.2에서 채운다)

## 3. step2.3 이미지 크기 최적화

(step2.3에서 채운다)

## 4. step2.4 Compose로 APP · DB 함께 실행

(step2.4에서 채운다)
