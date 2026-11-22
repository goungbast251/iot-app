# 단계별 계획 (2026-11-16 개정: step2.5 → step2.1 ~ 2.4)

같은 앱, 같은 테스트 시나리오([TC-01 ~ TC-16](test-scenarios.md))를 실행 환경만 바꿔 가며 확인한다. 모든 단계의 끝은 **자동 검증 16개 중 16개 통과**다.

## 1. 전체 단계

| 단계 | 내용 | 핵심 산출물 | 상태 |
|---|---|---|---|
| step1 | 로컬 직접 실행 (이미지 · 컨테이너 없음) | [워크로드 분석](workload-analysis.md), [테스트 시나리오](test-scenarios.md), [안내서](step1-runbook.md) | 완료 (11/16) |
| step2 | Docker 이미지 · 컨테이너 (`docker run`, compose 없음), 2.1 ~ 2.4 작업은 하지 않은 기본 형태 | Dockerfile 5개(줄별 설명), 최소 `.dockerignore`(비밀 정보 등), HEALTHCHECK, 레지스트리 push(linux/amd64), [안내서](step2-runbook.md) | 완료 (11/16) |
| **step2.1** | root가 아닌 사용자로 실행 (**sensor-worker · dashboard-api · web 3개만**, 11/17 결정) | 컨테이너 안의 실행 사용자 확인 결과, [step2.1 안내서](step2.1-runbook.md) (3개 기준), [이전 안내서 1장](step2x-runbook.md#1-step21-root가-아닌-사용자로-실행) (5개 기준), [보고서 1장](step2x-report.md#1-step21-root가-아닌-사용자로-실행) | 완료 (11/16) |
| **step2.2** | 이미지 빌드 속도 최적화 (Dockerfile 명령 순서, 빌드 캐시) (**3개만**, 11/17 다시 정리) | 개선 전후 빌드 시간 비교표, 소스만 바꾼 재빌드에서 재사용된 단계, [step2.2 안내서](step2.2-runbook.md) (3개 기준, 개선 전 = `:step2`), [이전 안내서 2장](step2x-runbook.md#2-step22-이미지-빌드-속도-최적화), [보고서 2장](step2x-report.md#2-step22-이미지-빌드-속도-최적화) | 완료 (11/16) |
| **step2.3** | 이미지 크기 최적화 (멀티 스테이지, 베이스 이미지 선택, 빌드 컨텍스트 제외) | 방법별 개선 전후 빌드 시간 · 이미지 크기 비교표, [step2.3 안내서](step2.3-runbook.md) (3개 기준, 개선 전 = `:step2.2`) | 완료 (11/17) |
| **step2.4** | Compose로 APP · DB 함께 실행 | `compose.yaml`과 실행 결과, [step2.4 안내서](step2.4-runbook.md) | 완료 (11/17) |
| step3 | EC2 위 Kubernetes (kubeadm 직접 구축, EKS 아님), 실제 IoT Core · SQS · DynamoDB · SNS | 원시 매니페스트 → Helm chart (Kustomize는 비교만, 11/22), Gateway API, 같은 시나리오 통과. [세부 계획](#3-step3-세부-계획-2026-11-18-확정) | 계획 확정 (11/18), 11/19부터 |
| step4 | AWS 전체 (EKS Auto Mode, KEDA, ALB) | 최종 아키텍처 | |

step2의 "compose 사용 안 함"은 step2에만 해당한다. step2.4에서 Compose를 쓴다.

## 2. step2.1 ~ 2.4 세부 계획

> **11/17 결정:** step2.1 ~ 2.3은 서비스 이미지 3개(`iot-sensor-worker`, `iot-dashboard-api`, `iot-web`)만 대상으로 한다. bridge(`iot-local`) · 시뮬레이터는 step2 이미지 그대로. step2.1은 [step2.1 안내서](step2.1-runbook.md)로 다시 정리했다 (step2 코드 `87293bb` + 커밋 `93506dc`의 Dockerfile 3개). step2.2도 [step2.2 안내서](step2.2-runbook.md)로 3개 기준으로 다시 정리했다 (개선 전 = `:step2`, 개선 후 = main Dockerfile. 스크립트 변수 `IMAGES="sensor-worker dashboard-api web"`, `up.sh`의 `TOOLS_TAG=step2`). 소스 한 줄 재빌드 43.2초 → 2.5초, 부품 목록 42.5초 → 28.2초 (3개 합계, 3회 중앙값). step2.3은 [step2.3 안내서](step2.3-runbook.md): 개선 전 = `:step2.2`(`ba5f729`), 커밋 ① `a250eb2` 바탕 alpine → ② `1b59aa5` 멀티 스테이지(web은 nginx-unprivileged, UID 101) → ③ `815fa9b` `.dockerignore` → ④ `278da36` web 2단계 nginx-unprivileged alpine-slim. 바탕 이미지 비교(4장: python 3.12 / slim / alpine / distroless / chainguard, node 3종, nginx 3종). 크기 1.68/1.73/1.73GB → 136/184/20MB(-93%), 처음 빌드 62.3 → 34.1초, 자동 검증 16/16. step2.4는 [step2.4 안내서](step2.4-runbook.md): 레포 맨 위 `compose.yaml`(커밋 `cbc0135`), 앱 3개는 `build:`로 `:step2.4`(Dockerfile은 step2.3 그대로), 도구 이미지는 `:step2`. `docker compose up -d --build --wait` 한 줄로 9개(init은 1회 후 `Exited (0)`), 자동 검증 16/16, `down` 한 줄. 아래 본문의 "5개"는 11/16 기준 기록이다.

### 공통 규칙

- **코드 기준점:** step2 상태는 커밋 **`87293bb`**다 (git 태그 `step2`로도 붙일 예정: 작업 환경에서는 태그 push가 막혀 있어 사용자가 노트북에서 `git tag -a step2 87293bb -m step2 && git push origin step2`). step2.1부터는 main의 Dockerfile을 바꿔 나가고, "개선 전" 측정이나 step2 안내서 재현이 필요하면 그 커밋을 꺼낸다: `git worktree add ../iot-app-step2 87293bb` (다른 폴더에 step2 코드를 꺼냄) 또는 `git switch --detach 87293bb` (돌아가기 `git switch main`).

- **기준선(개선 전)** = step2 이미지 (태그 `:step2`). step2는 2.1 ~ 2.4의 작업을 하나도 하지 않은 기본 형태다: root 실행, 소스 먼저 복사, 공식 기본판 바탕 이미지(`python:3.12`, `node:22`), web 한 단계(Vite 미리보기), 최소 `.dockerignore`, `docker run`. 단계마다 새 태그를 붙여 나란히 비교한다: `:step2.1`, `:step2.2`, `:step2.3`. 개선이 쌓이므로 각 단계의 "개선 전"은 바로 앞 단계다.
- **측정은 같은 컴퓨터에서, 명령 한 줄로** 다시 잴 수 있게 스크립트(`docker/measure.sh`)로 만든다. 표에는 측정한 컴퓨터와 날짜를 적는다.
- 단계마다 확인할 것: 이미지 5개 빌드 → 띄우기 → 상태 `healthy` → **자동 검증 16/16**.
- 안내서는 지금처럼 비전공자가 명령을 복사해 붙여 넣기만 하면 같은 결과가 나오게 쓰고, 실제 화면 그림을 넣는다.
- 공개 이미지 4개(mosquitto · dynamodb-local · elasticmq · moto)는 고치지 않는다. 실행 사용자 확인 결과만 함께 기록한다.

### step2.3 시작 체크리스트 (새 세션에서 이어서 할 때)

| 항목 | 내용 |
|---|---|
| 지금 상태 | step2.2 완료 (11/16). 이미지 `:step2` · `:step2.1` · `:step2.2` 각 5개. Dockerfile은 부품 목록 → 설치(캐시 마운트) → 소스 순서, 비루트 유지, healthy, 자동 검증 16/16, 자동 테스트 71개 |
| step2.2 결과 | [보고서 2장](step2x-report.md#2-step22-이미지-빌드-속도-최적화), [안내서 2장](step2x-runbook.md#2-step22-이미지-빌드-속도-최적화). 소스 한 줄 재빌드 합계 51.2초 → 3.2초, 부품 목록 재빌드 49.7초 → 36.4초. 크기 `:step2.2` = 1.62 ~ 1.73GB (pip · npm 보관함이 빠져 조금 작아짐) |
| 커밋 | step2.1 `93506dc` → step2.2 ① 명령 순서 `8f927b7` → ② 캐시 마운트 `2195871` (+ 문서 커밋). 2.3의 "개선 전"은 main의 step2.2 Dockerfile |
| 스크립트 | `build.sh` `TAG`(기본 `step2.2`), `up.sh` `IMAGE_TAG`(기본 `step2.2`), `push.sh` `STAGE`(기본 `step2.2`), `check-users.sh`, `measure.sh [폴더] [이름]`(시간 4경우 + 크기 열, 결과 `out/measure/<이름>/`). 2.3에서 기본값을 `step2.3`으로 올린다 |
| 2.3에서 할 것 | 방법 ①②③을 하나씩 적용하며 크기 · 빌드 시간 측정 (`measure.sh`의 크기 열 + `docker images`). 2.2의 순서와 캐시 마운트는 유지 (멀티 스테이지 1단계에 그대로) |
| 주의 | web을 nginx(`nginxinc/nginx-unprivileged:1.27-alpine`, UID 101, 8080)로 바꾸면 Vite 미리보기 · `.vite-temp` 줄이 사라지고, `/api` 프록시는 `services/web/nginx.conf`가 맡는다 (API_URL 처리 확인). HEALTHCHECK가 `node`를 쓰고 있으므로 nginx 이미지용으로 바꿔야 한다. alpine으로 바꾸면 `useradd`가 없다(`adduser -D -u 10001`) |
| 작업 환경 주의 | Claude 작업 환경에서는 바탕 이미지를 같은 이름의 인증서 추가판(`PIP_CERT` · `NODE_EXTRA_CA_CERTS` 포함)으로 덮어 써서 빌드하고, `BUILD_OPTS="--network host --build-arg HTTPS_PROXY=$HTTPS_PROXY"`로 프록시를 통과시킨다. 거기서 만든 이미지는 외부 레지스트리에 올리지 않는다. Docker Hub(`goungbast251`) push는 사용자가 노트북에서 |
| 커밋 | `main`에 바로 커밋 · push. 단계별 작업은 그 단계에서만 |

### step2.1 root가 아닌 사용자로 실행

| 항목 | 내용 |
|---|---|
| 왜 | 컨테이너가 뚫려도 root 권한을 갖지 못하게. Kubernetes(step3 · 4)의 `runAsNonRoot` 정책을 미리 통과하기 위해 |
| Python 이미지 4개 | 전용 사용자(UID 10001)를 만들고 `USER 10001`. 숫자로 적어야 Kubernetes가 비루트인지 판단할 수 있다. 앱 파일은 root 소유 · 읽기 전용으로 둔다 |
| web | step2의 web은 node 이미지 하나(Vite 미리보기 서버, 80번 포트)다. 1024 아래 포트는 root가 필요하므로 node 이미지의 기본 사용자 `node`(UID 1000)로 바꾸고 컨테이너 포트를 **8080**으로. 브라우저 주소 `localhost:8080`은 그대로, 실행 명령은 `-p 8080:8080`으로 바뀐다 |
| 영향 받는 곳 | Dockerfile 5개, `docker/up.sh`(web `-p 8080:8080`), web HEALTHCHECK 주소 |
| 주의 | **브리지(`iot-local`)는 `/app/out/iot-rule-errors.jsonl`에 쓴다** → 비루트 사용자가 쓸 수 있는 `/app/out`을 미리 만들어 소유자를 10001로 해야 한다 (안 하면 브리지가 Permission denied로 꺼짐). web의 Vite 미리보기가 `node_modules/.vite` 등에 쓰는지 실행해서 확인. tools 컨테이너(`sleep infinity`)와 `docker exec tools ...`도 비루트로 도는지 확인 |
| 자료에 남길 것 | **실행 사용자 확인 결과**: 컨테이너 10개 각각 `docker exec <이름> id`, `docker inspect --format '{{.Config.User}}'` 결과를 **적용 전 · 후 표**로. root로 파일 쓰기가 막히는지(예: `/app`에 파일 만들기 → Permission denied)도 한 줄 |
| 완료 기준 | 우리 이미지 5개 모두 root 아님(Python 4개 `uid=10001`, web `uid=1000`), 상태 healthy, 자동 검증 16/16 |

### step2.2 이미지 빌드 속도 최적화

| 항목 | 내용 |
|---|---|
| 지금 문제 | `COPY 소스 전체` → `pip install` 순서라, **코드 한 줄만 고쳐도 부품을 처음부터 다시 설치**한다 |
| 방법 ① 명령 순서 | 자주 안 바뀌는 것 먼저: `COPY requirements.txt` → `pip install` → `COPY 소스`. web은 `COPY package.json package-lock.json` → `npm ci` → `COPY 소스` → `npm run build` |
| 방법 ② 빌드 캐시 | BuildKit 캐시 마운트 `RUN --mount=type=cache,target=/root/.cache/pip`(npm은 `/root/.npm`) → 부품 목록이 바뀌어도 내려받은 파일을 다시 쓴다 |
| 측정 경우 | (a) 처음 빌드(캐시 비움) (b) 아무것도 안 바꾸고 다시 빌드 (c) **소스 한 줄만 바꾸고** 다시 빌드 (d) 부품 목록(requirements)만 바꾸고 다시 빌드 |
| 자료에 남길 것 | **개선 전후 빌드 시간 비교표** (이미지 5개 × 경우 a~d × 전/후 ①/후 ①+②), **소스만 바꾼 재빌드에서 재사용된 단계**(빌드 로그의 `CACHED` 줄 전후 비교) |
| 완료 기준 | (c)에서 `pip install` · `npm ci` 단계가 `CACHED`, 시간이 개선 전보다 짧음, 자동 검증 16/16 |
| 결과 (11/16) | **완료.** (c) 소스 한 줄 재빌드 합계 51.2초 → 3.2초, (d) 부품 목록 49.7초 → 36.4초 (3회 중앙값, 작업 환경). (c)에서 설치 단계 `CACHED`, (d)에서 pip 내려받기 0건. 자동 검증 16/16 |

### step2.3 이미지 크기 최적화

| 방법 | 하는 것 | 비교 대상 |
|---|---|---|
| ① 베이스 이미지 선택 | `python:3.12`(지금, 공식 기본판) vs `python:3.12-slim` vs `python:3.12-alpine`. 실제로 빌드 · 실행 · 자동 검증까지 되는 것 중 가장 작은 것을 고른다. web은 `node:22` vs `node:22-alpine`(빌드용), 서빙은 ②의 nginx | 이미지 크기, 빌드 시간, 동작 여부 |
| ② 멀티 스테이지 | Python: 1단계에서 가상환경(`/opt/venv`)에 부품을 설치하고, 2단계에는 그 가상환경과 소스만 복사 (pip 캐시 · 설치 찌꺼기 제외). web: 1단계 node에서 빌드 → 2단계 비루트 nginx(`nginxinc/nginx-unprivileged`, 8080)에 화면 파일만. 서빙도 개발용 미리보기 서버에서 운영용 nginx로 바뀐다 | 이미지 크기 |
| ③ 빌드 컨텍스트 제외 | step2의 `.dockerignore`는 비밀 정보 · `.git` · `.venv` · `node_modules`만 뺀다 → 테스트 코드 · 문서 · 캐시 · 개발용 부품 목록 · Docker 파일까지 넓혀 비교 | 보내는 재료 크기, 이미지 안 파일 수 · 크기, 빌드 시간 |
| 자료에 남길 것 | **방법별 개선 전후 빌드 시간 · 이미지 크기 비교표** (이미지 5개 × 방법 ①②③ × 전/후), 고른 베이스 이미지와 이유 |
| 완료 기준 | 이미지 5개 모두 step2보다 작음, 비루트 · healthy 유지, 자동 검증 16/16 |

> step2는 위 방법을 하나도 쓰지 않은 기본 형태(전체판 바탕 이미지, 한 단계, 최소 `.dockerignore`)로 만들어 두었다. 그래서 step2(또는 바로 앞 단계) 이미지가 그대로 "개선 전"이 된다.

### step2.4 Compose로 APP · DB 함께 실행

| 항목 | 내용 |
|---|---|
| 무엇 | 레포 맨 위 `compose.yaml` 하나로 10개(APP: bridge · sensor-worker · dashboard-api · web · simulator, DB · 인프라: dynamodb · elasticmq · moto · mosquitto, 초기화 1회)를 함께 띄운다 |
| 설계 | 설정은 지금처럼 `docker/env.docker`(`env_file`), 네트워크 · 이름은 Compose가 만든다. 초기화(`init_aws.py`)는 한 번 돌고 끝나는 서비스로, 브리지 · worker는 초기화가 성공한 뒤에 뜨게(`depends_on: condition: service_completed_successfully`). 시뮬레이터는 평소에 안 뜨고 필요할 때 `docker compose run`으로 |
| 실행 · 확인 명령 | `docker compose up -d --build --wait` → `docker compose ps`(상태 healthy) → `docker compose logs` → `docker compose run --rm simulator python -m sim.verify` → `docker compose down` |
| 자료에 남길 것 | **`compose.yaml` 전문과 줄별 설명**, **실행 결과** (`up` · `ps` · `logs` · 자동 검증 16/16 화면), step2 `docker run` 방식과 명령 수 비교 |
| 완료 기준 | 명령 한 줄로 전체가 뜨고 자동 검증 16/16, `down` 한 줄로 정리 |
| 결과 (11/17) | **완료.** [step2.4 안내서](step2.4-runbook.md) 0 ~ 15장. 띄우기 · 지우기 명령 11개 → 1개, 앱 3개 healthy, 실행 사용자 10001 · 10001 · 101 그대로, 자동 검증 16/16. 시뮬레이터는 `profiles: [sim]`, `run`으로 띄운 컨테이너는 `down`이 지우지 않으므로 `quit`으로 끈다 (안내서 P6) |

### 순서와 예상 시간

| 순서 | 단계 | 예상 | 의존 |
|---|---|---|---|
| 1 | step2.1 | 1시간 | 없음 |
| 2 | step2.2 | 1시간 30분 | 2.1의 Dockerfile 위에서 |
| 3 | step2.3 | 1시간 30분 | 2.2 위에서 (순서 최적화가 끝나야 크기 비교가 공정) |
| 4 | step2.4 | 1시간 | 2.3의 최종 이미지로 |
| 5 | 레지스트리 다시 올리기 | 15분 | 최종 이미지를 `step2.4` 태그로 push (step3에서 씀) |

11/17 안에 끝내고, 11/18 EC2 준비 → 11/19부터 step3.

### 문서 계획

| 문서 | 내용 |
|---|---|
| `docs/step2x-runbook.md` (새로) | 2.1 ~ 2.4 따라 하기: 명령 복사 · 붙여 넣기 + 실제 화면 그림 + 확인 방법 |
| `docs/step2x-report.md` (새로) | 자료: 실행 사용자 확인 결과, 비교표(빌드 시간 · 크기), 재사용된 단계, `compose.yaml`과 실행 결과 |
| `docs/step2-runbook.md` | **고치지 않는다** (step2 기준 문서). 커밋 `87293bb`가 이 안내서와 맞는 코드다 |
| `docker/measure.sh` | 빌드 시간 비교표를 다시 재는 스크립트 (step2.2에서 만듦). 2.3에서 크기 열을 비교에 씀 |

## 3. step3 세부 계획 (2026-11-18 확정)

EC2 3대 위에 kubeadm으로 Kubernetes를 직접 구축하고, EKS만 뺀 실제 AWS 서비스(IoT Core · SQS · SNS · DynamoDB)에 앱 3개를 올린다. 원시 매니페스트 → Helm chart 순서로 바꿔 가며 (Kustomize는 3.12에서 비교 후 쓰지 않기로 함, 11/22), 모든 하위 단계의 끝은 지금처럼 **자동 검증 16/16**이다.

참고 강의: "Kubernetes Core" (Rocky Linux 9, K8s v1.36, containerd SystemdCgroup, Calico IPIP, Pod 10.244.0.0/16, Service 10.96.0.0/12, 노드 cp 192.168.56.10 / worker1 .11 / worker2 .12).

### 결정 사항

| 항목 | 결정 |
|---|---|
| 인프라 생성 | AWS CLI 스크립트(강의 방식), WSL에서 실행. 이름 `iot-step3-*`, 태그 `Organization=iot`, `Project=step3` |
| AWS 서비스 | EKS만 빼고 모두 실제 AWS. mosquitto · dynamodb-local · elasticmq · moto · bridge · init은 쓰지 않음 |
| Pod의 AWS 자격 증명 | 워크로드별 IAM 사용자 키를 K8s Secret에 저장 (step4에서 Pod Identity로 교체) |
| 스토리지 | local-path. 대상은 verify Job 결과 보관 PVC (step4는 EBS) |
| 알림 | SNS 이메일 구독 |
| 패키징 | **Helm chart만** (11/22 변경. 처음엔 Kustomize overlay가 `helmCharts:`로 감싸는 구조). 환경 차이는 `values.yaml`(EC2) · `values-eks.yaml`(step4). 비교 · 이유: [step3.12](step3.12-helm-vs-kustomize.md) |
| kubectl | cp 노드에 SSH로 접속해서 사용 |
| 권한 | 앱마다 전용 SA, `automountServiceAccountToken: false`. K8s API를 쓰는 Pod는 만들지 않음. 운영자 Role 없음 |
| 앱 코드 | **수정 없음.** 이미지는 Docker Hub `goungbast251/*:step2.4` 그대로 |
| readiness | dashboard-api는 `/healthz` 그대로 (`/readyz`는 만들지 않음, 11/18 결정) |
| DynamoDB 연결 확인 | **시작 전 확인 + 관찰** (11/18 결정). ① dashboard-api · sensor-worker 모두 init container: 앱과 같은 이미지 · 같은 Secret으로 `iot_thresholds`에 GetItem 한 번 → 실패하면 `Init:Error`로 멈추고 앱은 뜨지 않음 (키 · 권한 · 리전 실수를 배포 때 잡음, 계획한 IAM 권한 안). ② 운영 중에는 관찰: dashboard-api `/api/*` 500, sensor-worker `sensor_worker_failures_total` 증가 · 재전달 → DLQ. readiness에 DynamoDB를 넣지 않는 이유: Pod 2개가 같은 DynamoDB를 쓰므로 빼도 받을 Pod가 없고 `/api` 전체가 503이 될 뿐 |
| web `/api` 프록시 | nginx.conf가 Docker DNS(`resolver 127.0.0.11`)와 짧은 이름 `dashboard-api`를 쓴다 → **init container**가 Pod의 `/etc/resolv.conf` nameserver와 `dashboard-api.iot.svc.cluster.local`로 conf를 만들어 emptyDir로 넘김. web 코드 · 이미지는 그대로 |
| simulator | WSL에서 실행 (클러스터에 올리지 않음). **확인할 때만 켜고 끝나면 끈다** (11/19 결정: 24시간 실행 안 함, 요청 요금 · 큐 쌓임 방지). verify 중에는 반드시 꺼져 있어야 한다 |
| verify | **필요할 때 직접 실행하는 Job** (CronJob은 쓰지 않음, 11/18 결정). 결과는 PVC에 저장 |
| 새 이미지 | `goungbast251/iot-simulator:step3` (verify Job용). Docker Hub의 `:step2`는 커밋 `87293bb`(step2.1 이전) 이미지라 root로 실행돼 `runAsNonRoot`를 통과하지 못함. simulator 코드는 그 뒤로 안 바뀌었고 Dockerfile만 비루트(UID 10001). Docker Hub push는 사용자가 노트북에서 |
| chart 밖에 두는 것 | **PVC `verify-results`와 Secret 3개(`aws-sensor-worker`, `aws-dashboard-api`, `iot-device-cert`)는 Helm chart에 넣지 않고 `kubectl`로 직접 관리** (11/18 결정). 원시 → Helm으로 바꿀 때 지워지지 않게 (3.7 결과 보존, 키는 Git 밖). chart는 이름으로만 참조 |
| 버전 고정 | Kubernetes v1.36(지원 종료 2027-06-28), Calico 3.33(1.35 ~ 1.37 테스트), Envoy Gateway **v1.10**(K8s 1.34 ~ 1.37, 지원 종료 2027-05-05). v1.8은 1.36 미지원 · 2026-11-08 지원 종료라 쓰지 않음 (11/18 확인) |
| 비밀값 | 키 · 인증서 · kubeconfig · join 명령은 레포 밖 `~/.iot-step3/`에만. `.gitignore`에 안전장치 패턴 추가 (11/18) |

필수 요소: 무중단 롤링 업데이트(readiness, 업데이트 파라미터, 정상 종료), Helm, Kustomize(base/overlay: EC2 · EKS → 3.12에서 Helm과 비교 · 정리, 적용은 Helm만), Gateway API로 노출, 리소스 요청 · 분산 배치 · PDB, 전용 ServiceAccount와 최소 권한.

강의 중 반영하지 않는 것: Sidecar(같은 Pod에 둘 이유가 없고 로그는 step4 Fluent Bit), DaemonSet(노드별 워크로드가 없어 관찰만), MetalLB · LoadBalancer(AWS에서 ARP가 동작하지 않음 → NodePort), NetworkPolicy(선택), Vagrant 스냅샷(EBS 스냅샷으로 대체).

### CronJob을 쓰지 않는 이유 (11/18)

verify(TC-01 ~ 16)는 simulator와 **같은 센서 6개**에 정해 둔 값을 보낸다. simulator와 같이 돌면:

1. simulator 값이 섞여 TC가 실패한다
2. seq 시작값이 "프로그램 시작 시각(ms)"이라 나중에 시작한 verify의 seq가 훨씬 크다 → verify가 끝난 뒤 simulator 메시지가 전부 "늦은 메시지(stale)"로 버려지고, 1분 뒤 센서 6개가 모두 offline이 된다 (simulator를 다시 켤 때까지)

그래서 verify는 사람이 순서를 지켜 직접 돌린다: **WSL simulator가 꺼져 있는지 확인 → verify Job → 16/16 확인.** (simulator는 11/19부터 확인할 때만 켜므로 verify 뒤에 다시 켜지 않는다)

### 매니페스트에서 맞출 값 (코드 기본값과 다른 것)

| 항목 | 이유 | 넣을 값 |
|---|---|---|
| `WORKER_HTTP_PORT` | sensor-worker 코드 기본값은 8080, step2 · 2.4는 `docker/env.docker`로 8081을 줬다 | ConfigMap에 `8081` (빠뜨리면 probe 실패로 재시작 반복) |
| `AWS_REGION` | boto3가 리전을 환경 변수로 받는다 | `ap-northeast-2` (엔드포인트 변수는 넣지 않음) |
| verify Job 명령 | `sim.verify`는 화면 출력만 한다. 종료 코드 0 통과 / 1 실패 / 2 연결 실패 | `bash -o pipefail -c "python -m sim.verify \| tee /results/<시각>.log"` (`pipefail`이 없으면 실패해도 Job이 성공으로 찍힘) |
| verify Job 시간 | 약 4분 + 직전 알림이 5분 안이면 최대 5분 더 기다림 | `activeDeadlineSeconds` 900 정도 |
| verify client ID | simulator(`iot-sensor-sim`)와 동시에 연결되지 않게 | `SIM_MQTT_CLIENT_ID=iot-sensor-verify`, 인증서 파일 마운트, `fsGroup: 10001` |
| verify 알림 | TC-07 ~ 11이 실제 SNS 알림을 보낸다 | 돌릴 때마다 이메일이 여러 통 온다 (정상) |
| 임계치 초기값 | `local/init_aws.py`는 `main()`에서만 실행을 거부한다 | `seed-thresholds.py`가 `seed_thresholds(table, path)`를 import해서 재사용 |

### 레포에 추가할 구조

```
infra/step3/ec2/     create · stop · start · delete-cluster.sh
infra/step3/aws/     create · delete-resources.sh, seed-thresholds.py, iam/*.json
infra/step3/node/    prepare-node.sh, kubeadm-config.yaml, calico 수정값
infra/step3/stop-step.sh   단계를 마칠 때 요금 멈추기 (simulator · EC2 정지 + 점검)
infra/step3/check/   probe-loop.sh (요청 실패 세기), check-seq.py (seq 연속성으로 데이터 누락 확인)
deploy/kubectl/      chart 밖에서 직접 관리: pvc-verify-results.yaml, Secret 만드는 명령 안내 (값은 ~/.iot-step3/)
deploy/raw/          원시 매니페스트 (3.6 ~ 3.11)
deploy/charts/iot-app/
docs/step3-runbook.md, docs/step3-report.md
```

`infra/`, `deploy/`는 `.dockerignore`에 넣었다 (이미지 빌드 재료에서 뺌, 11/18).

### 무중단 · 누락 측정 (3.9 · 3.10, 11/18 결정)

| 스크립트 | 하는 일 | 쓰는 곳 |
|---|---|---|
| `infra/step3/check/probe-loop.sh` | WSL에서 Gateway NodePort로 `/api/sensors`와 `/`를 0.2초마다 부르고, 200이 아닌 응답과 연결 실패를 시각과 함께 센다. 끝나면 총 요청 · 실패 수 출력 | 3.9 기준선(probe · preStop 없음), 3.9 개선 후, 3.10 drain (PDB 있을 때 · 없을 때) |
| `infra/step3/check/check-seq.py` | 지정한 시간대의 `iot_sensor_readings`를 센서별로 조회해 seq가 1씩 빠짐없이 이어지는지 확인 (같은 seq는 같은 키라 중복으로 쌓이지 않음). 빠진 seq 목록 출력 | 3.9 sensor-worker 교체 직후 (TTL 1시간이라 바로 실행) |

### 하위 단계

| 단계 | 내용 | 완료 기준 |
|---|---|---|
| 3.0 클라우드 VM ([안내서](step3.0-runbook.md), `infra/step3/ec2/`) | 강의 01-04 스크립트에서 ORG · PROJECT만 변경. VPC 192.168.0.0/16, 서브넷 192.168.56.0/24, IGW, 라우팅 테이블. 보안 그룹: 같은 그룹 전체 허용(**프로토콜 `-1` = 모든 트래픽**. Calico IPIP는 IP 프로토콜 4라 "모든 TCP"로는 노드 간 Pod 통신이 안 됨) + 내 IP에서 22 · 30000-32767. **인스턴스 프로필(IAM 역할) 없음, IMDSv2 필수 · 홉 제한 1** (`--metadata-options HttpTokens=required,HttpPutResponseHopLimit=1`: Pod가 노드 자격 증명을 가져가지 못하게). Rocky 9, t3.medium, 30GB gp3, 사설 IP 고정. stop(**WSL simulator 먼저 끄기** → worker → cp), start(cp 먼저, 보안 그룹 IP 갱신 → 노드 Ready. simulator는 확인할 때만), delete(역순). 끈 동안 simulator가 돌면 SQS에 메시지가 쌓여(보관 4일) 켤 때 한꺼번에 처리되고 비용도 나감. t3는 기본 unlimited 크레딧이라 부하 시험은 짧게 | 3대 접속, 사설 IP 통신 |
| 3.1 노드 준비 ([안내서](step3.1-runbook.md), `infra/step3/node/prepare-node.sh`) | 패키지 갱신 · 재부팅, hosts, chronyd, SELinux permissive, ip_forward, containerd SystemdCgroup, v1.36 저장소 exclude 고정(패키지 **1.36.5** 고정, 3.2 kubeadm-config와 같게), crictl, `--node-ip`. worker는 `prepare-node.sh` | `crictl` RuntimeApiVersion v1 |
| 3.2 Control Plane ([안내서](step3.2-runbook.md), `infra/step3/node/kubeadm-config.yaml`) | kubeadm-config(advertise .10, podSubnet · serviceSubnet, serverTLSBootstrap) → init, join 명령 보관(레포 밖), kubeconfig, static Pod 확인, NotReady 기록, 서빙 CSR 승인 | static Pod 4개 Running |
| 3.3 worker 조인 ([안내서](step3.3-runbook.md)) | token create(TTL 2h), join 2대, worker 서빙 CSR 요청자 확인 후 승인, label · taint 확인, 조인 후 토큰 삭제, (배우기) 제거 · 재조인, 정지 · 기동 후 복귀 | 노드 3개 등록, 재기동 후 복귀 |
| 3.4 Calico ([안내서](step3.4-runbook.md), `infra/step3/node/calico.yaml`) | 공식 calico.yaml **v3.33.1**에서 CIDR 10.244.0.0/16, `IP_AUTODETECTION_METHOD=kubernetes-internal-ip` 두 곳만 변경, IPIP Always(VPC가 Pod IP를 모르므로 오버레이), MTU 자동(eth0 9001 → 8981) | 노드 Ready, 노드 간 Pod ping, DNS |
| 3.5 AWS 서비스 ([안내서](step3.5-runbook.md), `infra/step3/aws/`) | SQS + DLQ, SNS + 이메일, DynamoDB 6개 + TTL + seed, IoT 인증서(`~/.iot-step3/certs`), ATS 엔드포인트, IoT 정책(client ID `iot-sensor-sim` · `iot-sensor-verify`, Publish `sensors/*/telemetry`), IoT Rule + 역할 + 에러 로그, IAM 사용자 2명(실제 쓰는 호출만, 리소스 범위 제한)과 키, delete 스크립트 | WSL simulator → IoT Core → SQS 도착 |
| 3.6 원시 매니페스트 ([안내서](step3.6-runbook.md), `deploy/raw/`, `deploy/kubectl/create-secrets.sh`) | ns `iot`, ConfigMap(엔드포인트 변수 없이), Secret(`aws-sensor-worker`, `aws-dashboard-api`, `iot-device-cert`) + ConfigMap `iot-aws`(SNS 토픽 ARN · IoT 엔드포인트: 계정 값이라 Git 밖, 11/19)는 `create-secrets.sh`가 `~/.iot-step3/`에서 읽어 `apply --server-side`로, 앱 3개 Deployment + Service, probe, runAsNonRoot, web init container, DynamoDB 확인 init container(dashboard-api · sensor-worker), verify Job. 확인 실습: Secret 키를 일부러 틀리게 → `Init:Error` 확인 후 되돌림 | port-forward로 16/16, 이메일 알림 |
| 3.7 스토리지 ([안내서](step3.7-runbook.md), `infra/step3/node/local-path-storage.yaml` v0.0.37) | local-path 설치(WaitForFirstConsumer), PVC `verify-results`(`deploy/kubectl/pvc-verify-results.yaml`, `kubectl apply`로 직접) 바인딩 지연 관찰, UID 10001이 `/results`에 쓸 수 있는지 확인(local-path는 hostPath라 `fsGroup`이 소유자를 바꾸지 않음), verify Job 결과 로그를 PVC에 저장, PV nodeAffinity와 노드 고정 확인 | 두 번 실행한 결과 파일이 PVC에 남음 |
| 3.8 Gateway API ([안내서](step3.8-runbook.md), `deploy/raw/gateway/`) | cp에 Helm v4.3.1 설치(3.13에서 당김), Envoy Gateway **v1.10.0** Helm 설치(Gateway API CRD v1.6.1), EnvoyProxy로 NodePort 30080 고정 · externalTrafficPolicy Cluster(기본 Local과 비교 실습) · 이름 `envoy-iot-gw`, GatewayClass, Gateway, HTTPRoute(`/api` → dashboard-api:8000, `/` → web:8080), 선택: weight 분할 | 외부에서 화면 · API 접속 |
| 3.9 무중단 롤링 ([안내서](step3.9-runbook.md), `infra/step3/check/`) | 기준선(probe · preStop 없이 교체할 때 실패 건수) → maxUnavailable 0, maxSurge 1, minReadySeconds 5, progressDeadlineSeconds 120, readiness 촘촘히, startupProbe(api, 실측 시작 약 3초) · readiness 1초 · preStop sleep 2(web, api. 실측 Envoy 반영 0.3초 안 + 여유. kubelet `sleep` 동작이라 이미지에 명령 불필요), grace 30초(worker 포함, long poll 상한 20초). 값은 5.1 실측(시작 시간 · 옛 Pod 마지막 요청 → 종료 신호)으로 정한다. 측정 함수 `measure`(probe-loop 90초 + `rollout restart`)로 기준선 ① 지금 그대로 · ② probe 없음 · 개선 후를 같은 방법으로 잰다. 실패한 롤아웃 → `rollout undo` → 매니페스트 동기화 | 교체 중 요청 실패 0건 (`probe-loop.sh`), sensor-worker 교체 중 데이터 누락 없음 (`check-seq.py`) |
| 3.10 리소스 · 분산 · PDB ([안내서](step3.10-runbook.md), metrics-server v0.9.1, `top-sample.sh`) | metrics-server, `top` 실측으로 requests · limits, QoS, replicas 2 + topologySpread(maxSkew 1, DoNotSchedule, nodeTaintsPolicy Honor, matchLabelKeys pod-template-hash), PDB minAvailable 1, 요청을 보내면서 drain, uncordon 후 재분산, PDB 없을 때와 비교 | drain 중 실패 0건 (`probe-loop.sh`) |
| 3.11 전용 SA ([안내서](step3.11-runbook.md), `deploy/raw/01-serviceaccounts.yaml`, `sa-check.sh`) | SA 4개(sensor-worker, dashboard-api, web, verify) + `default` 토큰 끄기, serviceAccountName, 토큰 폴더 없음 · `auth can-i --list` 확인, Pod에서 IMDS(169.254.169.254) 자격 증명을 못 가져오는지 확인, SA와 IAM 대응표 | 4개 모두 토큰 없음, IMDS 차단 |
| 3.12 Helm vs Kustomize ([비교 문서](step3.12-helm-vs-kustomize.md)) | 실행 없음. 두 도구를 이 프로젝트 기준으로 비교: 방식(템플릿 vs overlay), Helm으로 안 되는 것(열지 않은 필드 patch · 설정 변경 자동 재시작 · CRD 업그레이드), Kustomize로 안 되는 것(조건 · 반복 · release 기록 · 묶음 rollback · 정리), 둘 다 쓰지 않는 이유(`helmCharts`는 렌더링만 → Helm 장점이 사라짐). **결정: Helm chart만** (11/22) | 선택과 이유, 3.13 계획 |
| 3.13 Helm chart 적용 ([안내서](step3.13-runbook.md), `deploy/charts/iot-app`, `chart-vs-raw.py`) | `deploy/charts/iot-app`. values로 이미지 · replicas · resources · probe · 롤링 · 분산 · Secret 이름/사용 여부 · PVC 이름 · Gateway 분리 (PVC · Secret · ConfigMap `iot-aws` 자체는 chart 밖). SA 4개는 chart 안. `values-eks.yaml`(Secret 참조 끔, ECR 자리)은 렌더링 검증만. checksum/config 주석, lint, template + kubeconform, 원시 매니페스트와 렌더링 diff. 전환: **`helm install --take-ownership`으로 기존 리소스를 지우지 않고 넘겨받기 + `probe-loop` 실패 0** (처음 계획의 delete → install 중단 대신). upgrade, history, rollback | 전환 중 실패 0, 같은 시나리오 16/16, eks values 렌더링 통과 |
| 3.14 정리 | runbook과 report, step3 · step4 차이표, AWS와 EC2 삭제 후 고아 자원 0 확인 | 고아 자원 0 |

### 작업 규칙

- 안내서(runbook)는 step2.x와 같은 형식: 명령 복사 · 붙여 넣기만으로 같은 결과, 단계마다 완료 기준과 확인 방법, 실제 화면 그림
- 공인 IP는 기동할 때마다 바뀐다 (start 스크립트가 보안 그룹을 갱신)
- verify가 도는 동안 WSL simulator는 끈다
- **3.5부터 각 단계를 마칠 때마다 `bash infra/step3/stop-step.sh`** (11/19): simulator · port-forward 끄기 → EC2 정지 → 남은 요금 점검(인스턴스 `stopped`, EIP · NAT · LB 0개, 큐 0). AWS 서비스는 지우지 않는다 (쓴 만큼 과금이라 보내는 쪽만 끄면 0에 가깝다). 남는 것은 EBS 90GB 저장 요금뿐. 각 runbook 끝에 이 단계를 넣는다
- t3.medium 자원이 부족하면 3.10에서 다시 판단한다
- 사용자 확인 없이 AWS 리소스를 만들거나 지우지 않는다. Docker Hub push는 사용자가 직접 한다

## 4. step4 (요약)

- EKS Auto Mode, 2개 가용 영역, KEDA, ALB, Grafana
- step3에서 바꾸는 것: IAM 사용자 키 Secret → Pod Identity, local-path → EBS(gp3), NodePort → ALB, Docker Hub → ECR, `overlays/eks`를 실제 배포에 사용
- 공통: 이미지 태그 `latest` 금지
