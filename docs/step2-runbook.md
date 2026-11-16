# step2 따라 하기: 같은 시스템을 Docker 컨테이너로 띄우기

step1에서 내 컴퓨터에 직접 설치해서 돌린 시스템을, 이번에는 **Docker 컨테이너**로 띄운다. 하는 일과 화면은 step1과 똑같고, **띄우는 방법만 바뀐다.**

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. 고쳐 쓸 곳은 없다.
- 상자마다 **"이렇게 보이면 성공"** 그림이 있다. 내 화면과 같으면 다음으로 넘어간다.
- 다르면 그 자리에서 멈추고 [9장 문제 해결](#9-문제-해결)에서 같은 증상을 찾는다.

> 그림 속 화면은 2026-11-16에 이 문서의 명령을 그대로 실행해 찍은 **실제 화면**이다.
> 긴 글자(컨테이너 ID), 시각, 숫자는 내 화면과 다를 수 있다. **모양과 굵은 글자**가 같으면 성공이다.
> 노란 글자(`← ...`)와 노란 테두리는 설명을 위해 덧붙인 것이다.
> step1을 먼저 해 봤다고 생각하고 쓴 문서다. 터미널 조작이 낯설면 [step1 안내서 0.3](step1-runbook.md#03-터미널-기본-조작)을 먼저 본다.
> "설명 그림"은 따로 그린 그림이다. 7장의 레지스트리 화면은 내 컴퓨터 안의 연습용 레지스트리(`localhost:5001`)로 찍었다. Docker Hub(`goungbast251`)에서는 주소만 다르다.

**step2 과제와 이 문서의 위치**

| 과제 | 완성 기준 | 이 문서 |
|---|---|---|
| 이미지 빌드 | Dockerfile을 작성하고 각 명령의 역할을 설명, 불필요한 파일은 빌드에서 제외 | [2.0 Dockerfile 한 줄씩 읽기](#20-dockerfile-한-줄씩-읽기), [2.2 만들기](#22-이미지-5개-만들기), [2.4 무엇이 들어갔나](#24-이미지에-무엇이-들어갔나-dockerignore) |
| 컨테이너 실행 | 설정을 환경 변수로 지정해 컨테이너로 실행하고 테스트 시나리오 통과, 로그 · 상태 확인 | [3장 띄우기](#3-컨테이너-띄우기) (`--env-file`), [4.10 자동 검증](#410-자동-검증-시나리오-16개를-한-번에), [3.10 상태](#310-처음부터-끝까지-확인) · [5.1 로그](#51-로그-보기) |
| 이미지 배포 | 태그를 붙여 레지스트리에 push, EKS 노드용 `linux/amd64` 이미지 포함 | [7장 이미지 배포](#7-이미지-배포-레지스트리에-올리기) |

---

## 목차

- [0. 시작 전에 알아 둘 것](#0-시작-전에-알아-둘-것)
- [1. 준비하기 (처음 한 번만)](#1-준비하기-처음-한-번만)
- [2. 이미지 만들기](#2-이미지-만들기)
- [3. 컨테이너 띄우기](#3-컨테이너-띄우기)
- [4. 기능 하나씩 확인하기 (시나리오 9개)](#4-기능-하나씩-확인하기-시나리오-9개)
- [5. Docker 다뤄 보기](#5-docker-다뤄-보기)
- [6. 끄기와 다시 켜기](#6-끄기와-다시-켜기)
- [7. 이미지 배포 (레지스트리에 올리기)](#7-이미지-배포-레지스트리에-올리기)
- [8. 자동 테스트](#8-자동-테스트)
- [9. 문제 해결](#9-문제-해결)
- [10. 용어 풀이](#10-용어-풀이)
- [11. 한눈에 보기 (부록)](#11-한눈에-보기-부록)

---

## 0. 시작 전에 알아 둘 것

### 0.1 이 문서의 순서

![이 문서의 순서](images/runbook2/order.png)

| 부분 | 처음 | 두 번째부터 |
|---|---|---|
| 1장 Docker 설치 | 15분 | 안 함 |
| 2장 이미지 만들기 | 10분 (내려받기 포함) | 코드를 고쳤을 때만 |
| 3장 띄우기 | 10분 (내려받기 포함) | 1분 (스크립트 한 줄) |
| 4장 기능 확인 | 15분 | 15분 |
| 7장 레지스트리에 올리기 | 30분 ~ 1시간 (이미지가 커서) | 코드를 고쳤을 때만 |

### 0.2 Docker가 뭔가

![Docker 한 장 요약](images/runbook2/concept.png)

| 말 | 뜻 | 이 문서에서 |
|---|---|---|
| **이미지** | 프로그램 + Python + 부품을 통째로 담은 상자 (붕어빵 틀) | 우리가 만드는 것 5개 + 남이 만든 것 4개 |
| **컨테이너** | 이미지를 꺼내서 실제로 돌리는 것 (붕어빵) | 10개 |
| **Dockerfile** | 이미지에 무엇을 담을지 적은 레시피 | 서비스 폴더마다 하나 |
| **네트워크** | 컨테이너끼리 이름으로 서로 찾게 해 주는 울타리 | `iot-net` 하나 |

### 0.3 무엇이 어떻게 띄워지나

![step2 구성](images/runbook2/flow.png)

step1과 비교하면:

| 역할 | step1 | step2 |
|---|---|---|
| 센서 값 접수 (= IoT Core) | 내 컴퓨터에 설치한 Mosquitto | `mosquitto` 컨테이너 (공개 이미지) |
| 대기 줄 (= SQS) | moto 서버 | `elasticmq` 컨테이너 (공개 이미지) |
| 장부 (= DynamoDB) | moto 서버 | `dynamodb` 컨테이너 (AWS가 만든 공개 이미지) |
| 알림 (= SNS) | moto 서버 | `moto` 컨테이너 (알림 용도로만) |
| 브리지 · worker · API · 시뮬레이터 | `python ...`로 직접 실행 | 우리가 만든 이미지로 컨테이너 실행 |
| 화면 | `npm run dev` (개발용 서버) | `web` 컨테이너: 빌드한 화면 파일을 Vite 미리보기 서버로 (step2.3에서 nginx로 바꿈) |
| 확인 도구 | 내 컴퓨터의 Python | `tools` 컨테이너 안에서 실행 (`docker exec tools ...`) |
| 설정 | `source local/env.local.sh` | `--env-file docker/env.docker` |
| 터미널 탭 | 7개 | **2개** |
| 브라우저 주소 | `localhost:5173` | **`localhost:8080`** |

> **왜 이렇게 하나?** 이미지는 한 번 만들면 어느 컴퓨터에서든 똑같이 돈다. step3(Kubernetes) · step4(AWS)에서도 **여기서 만든 이미지를 그대로** 올린다.
> 그리고 내 컴퓨터에 Python 부품을 설치할 필요가 없어진다 (Docker만 있으면 된다).

### 0.4 터미널 탭 2개

![터미널 2개](images/runbook2/terminals.png)

- **T1(명령 탭)**: 이미지 만들기, 컨테이너 띄우기, 확인 명령을 모두 여기서 한다
- **T2(시뮬레이터 탭)**: 시뮬레이터에 `set ...`, `drop ...` 명령을 입력한다

컨테이너는 `-d`(뒤에서 돌기) 옵션으로 띄우므로 **T1을 닫아도 꺼지지 않는다.** step1처럼 탭을 계속 열어 둘 필요가 없다.

### 0.5 다 끝났는지 판단하는 기준

- [ ] 1. `docker run --rm hello-world`가 "Hello from Docker!"를 보여 줌
- [ ] 2. 이미지 5개를 만듦 (`iot-...:step2`)
- [ ] 3. 컨테이너 10개가 모두 `Up`
- [ ] 4. 브라우저 `localhost:8080`에 센서 6개가 "모두 정상"으로 보임
- [ ] 5. 시나리오 S1~S9가 step1과 같은 결과 (spike 알림 없음 / sustained 위험 · 복구 / 중복 방지 / drift 경고 → 위험 / invalid 걸러짐 / 중복 · 순서 / burst / 끊김 / 전체 끊김)
- [ ] 6. worker 컨테이너를 멈추면 대기 줄에 쌓이고, 다시 켜면 처리됨
- [ ] 7. dynamodb 컨테이너를 다시 켜면 장부가 사라지는 것을 보고, 다시 만들어 복구함
- [ ] 8. 모두 지우고 스크립트 한 줄로 다시 띄워 같은 화면이 나옴
- [ ] 9. 자동 테스트를 컨테이너 안에서 실행해 통과 (8 · 28 · 24 · 11)
- [ ] 10. 자동 검증 **16개 중 16개 통과** (step1과 같은 시나리오 TC-01 ~ TC-16) — 4.10
- [ ] 11. 비밀 정보(인증서 등)가 이미지에 들어가지 않음 (`.dockerignore`) — 2.4
- [ ] 12. worker · API · web이 `(healthy)` — 3.10
- [ ] 13. 이미지 5개를 태그 2개(`step2`, `step2-커밋`)로 Docker Hub에 push, 모두 `linux/amd64` — 7.4 (연습: 7.2)
- [ ] 14. 레지스트리에서 받은 이미지로 다시 띄워 자동 검증 16개 중 16개 통과 — 7.4 ⑤ (연습: 7.3)

---

## 1. 준비하기 (처음 한 번만)

Windows 시작 메뉴에서 **Ubuntu**를 연다. 이 장의 명령은 모두 이 창 하나에서 차례로 실행한다.

### 1.1 step1이 켜져 있으면 끄기

step1에서 띄운 프로그램이 같은 통로(포트)를 쓰고 있으면 step2 컨테이너가 뜨지 않는다.

1. step1 탭(T1~T7)이 열려 있으면 각 탭에서 `Ctrl` + `C` (시뮬레이터는 `quit`)로 끄고 닫는다.
2. 내 컴퓨터에 설치한 Mosquitto를 끈다 (비밀번호를 물으면 Ubuntu 비밀번호):

```bash
sudo service mosquitto stop
```

### 1.2 Docker가 이미 있는지 확인

```bash
docker --version
```

| 결과 | 다음 |
|---|---|
| `Docker version 2x.x.x ...` | 1.3을 건너뛰고 [1.4](#14-docker-켜고-시험하기)로 |
| `command not found` 또는 Docker Desktop 안내 문구 | [1.3](#13-docker-설치)으로 |

> Windows에 **Docker Desktop**을 이미 설치해서 쓰고 있다면 1.3을 하지 말고, Docker Desktop의 Settings → Resources → WSL integration에서 Ubuntu를 켠 뒤 1.4로 간다. 둘을 같이 설치하면 서로 꼬인다.

### 1.3 Docker 설치

Docker 공식 설치 스크립트를 내려받아 실행한다. 아래 상자를 **통째로** 붙여 넣는다. 2~5분 걸린다.

```bash
curl -fsSL https://get.docker.com -o get-docker.sh
sudo sh get-docker.sh
```

중간에 **`WSL DETECTED: We recommend using Docker Desktop for Windows.`** 라는 안내가 나오고 20초 멈춘다. **그대로 기다리면** 설치가 계속된다 (Ctrl + C 누르지 않기).
마지막에 `Client: Docker Engine` · `Server: Docker Engine` 정보가 나오면 설치된 것이다.

이어서 `sudo` 없이 `docker`를 쓸 수 있게 내 계정을 docker 그룹에 넣는다:

```bash
sudo usermod -aG docker $USER
```

> **여기서 Ubuntu 창을 완전히 닫고 다시 연다.** 그룹 변경은 새 창부터 적용된다.

### 1.4 Docker 켜고 시험하기

Docker 엔진을 켠다. **컴퓨터를 켤 때마다(Ubuntu를 처음 열 때마다) 한 번** 해야 한다.

```bash
sudo service docker start
```

`Starting Docker: docker` 또는 아무 말 없이 `$`가 나오면 된다. 이제 시험:

```bash
docker --version
docker run --rm hello-world
```

이렇게 보이면 성공 — **`Hello from Docker!`**:

![Docker 확인](images/runbook2/s-docker.png)

`permission denied ... docker.sock`이 나오면 [P1](#p1-permission-denied--dockersock). `Cannot connect to the Docker daemon`이면 [P2](#p2-cannot-connect-to-the-docker-daemon). → **완료 기준 1번**

### 1.5 레포 최신으로 받기

```bash
cd ~/iot-cloud/iot-app
git pull
ls docker
```

이렇게 보이면 성공 — `docker` 폴더에 파일 6개:

```
build.sh  down.sh  env.docker  push.sh  test.sh  up.sh
```

레포가 아예 없으면 [step1 안내서 1.5 (나)](step1-runbook.md#15-레포프로젝트-파일-받기)로 먼저 받는다.

> **이 안내서는 레포 커밋 `87293bb`(step2 완료 시점) 코드 기준이다.** main은 이후 step2.1 ~ 2.4로 계속 바뀐다 (비루트 사용자, web 포트 8080 등, 바뀐 뒤의 따라 하기는 [step2.x 안내서](step2x-runbook.md)). 나중에 이 안내서를 그대로 따라 하려면 아래로 step2 시점 코드로 바꾼 뒤 진행하고, 끝나면 `git switch main`으로 돌아온다:
>
> ```bash
> cd ~/iot-cloud/iot-app
> git fetch
> git switch --detach 87293bb
> ``` `git pull`이 안 되면 [step1 P11](step1-runbook.md#p11-git-pull이-안-됨).

### 1.6 포트(통로 번호)가 비었는지 확인

```bash
ss -ltn | grep -E ':(1883|8000|8080|8081) ' ; echo 검사 끝
```

`검사 끝` **한 줄만** 나오면 성공. 다른 줄이 있으면 [P4](#p4-port-is-already-allocated--address-already-in-use).

---

## 2. 이미지 만들기

우리 프로그램 5개를 각각 이미지로 만든다. 모든 명령은 **T1**에서, **레포 맨 위 폴더**(`~/iot-cloud/iot-app`)에서 실행한다.

### 2.0 Dockerfile 한 줄씩 읽기

Dockerfile은 "이미지에 무엇을 어떤 순서로 담을지" 적은 레시피다. 위에서 아래로 한 줄씩 실행되며, 줄마다 층(레이어)이 하나씩 쌓인다.

![Dockerfile 읽는 법](images/runbook2/dockerfile.png)

**명령 정리** (이 프로젝트의 Dockerfile 5개에 나오는 것 전부)

| 명령 | 하는 일 | 이 프로젝트에서 |
|---|---|---|
| `FROM 이미지` | 바탕 이미지를 정한다. 그 위에 쌓는다 | 공식 기본판 `python:3.12` (Python 4개), `node:22` (web) |
| `WORKDIR 폴더` | 이후 명령의 기준 폴더 (없으면 만듦) | `/app` |
| `COPY 내 컴퓨터 → 이미지` | 파일 복사. `.dockerignore`에 적은 것은 빠진다 | 서비스 폴더, 스키마 폴더 |
| `RUN 명령` | 이미지를 **만드는 중에** 명령 실행 | `pip install …`, `npm ci && npm run build` |
| `ENV 이름=값` | 기본 환경 변수. 실행할 때 `--env-file` · `-e`로 바꿀 수 있다 | `WORKER_HTTP_PORT=8081`, `PYTHONUNBUFFERED=1`(로그 바로 출력), web의 `API_URL` |
| `EXPOSE 포트` | 쓰는 포트를 적어 둔다 (문서 역할, 실제로 여는 건 `docker run -p`) | 8081, 8000, 80 |
| `HEALTHCHECK … CMD 명령` | Docker가 주기적으로 실행해 컨테이너가 건강한지 판단 → `docker ps`에 `(healthy)` | worker · API: `/healthz` 호출, web: 첫 화면 요청 (node로) |
| `CMD [...]` | 컨테이너가 **켜질 때** 실행할 명령 (`docker run 이미지 다른명령`으로 바꿀 수 있다) | `python -m app.main`, `uvicorn …`, `python -m sim …`, `npx vite preview …` |

**Dockerfile 5개 한눈에** (실제 파일에는 줄마다 설명 주석이 있다)

| 이미지 | Dockerfile | 바탕 | 담는 것 | 실행 명령 | 상태 검사 |
|---|---|---|---|---|---|
| `iot-local` | `local/Dockerfile` | python:3.12 | `local/` + 임계치 초기값 | 브리지 (`python local/rule_bridge.py`) | 없음 |
| `iot-sensor-worker` | `services/sensor-worker/Dockerfile` | python:3.12 | 서비스 코드 + 스키마 파일 | `python -m app.main` | `:8081/healthz` |
| `iot-dashboard-api` | `services/dashboard-api/Dockerfile` | python:3.12 | 서비스 코드 | `uvicorn … --host 0.0.0.0 --port 8000` | `:8000/healthz` |
| `iot-simulator` | `simulator/Dockerfile` | python:3.12 | 시뮬레이터 + 자동 검증 | `python -m sim --publisher mqtt` | 없음 (명령 입력용) |
| `iot-web` | `services/web/Dockerfile` | node:22 | 화면 소스 + 부품 + 빌드한 화면 파일(`dist`) | `npx vite preview --port 80` (`/api`는 `API_URL`로 넘김) | `http://localhost/` |

> **step2의 Dockerfile은 일부러 가장 기본 형태다.** 아래는 다음 단계에서 하나씩 고치고, 고치기 전후를 숫자로 비교한다 ([단계별 계획](roadmap.md)).
>
> | 지금 (step2) | 고치는 단계 |
> |---|---|
> | 컨테이너 안에서 **root**로 실행된다 (`USER` 없음) | step2.1 |
> | 소스를 먼저 복사하고 부품을 설치해서, **코드 한 줄만 고쳐도 부품을 처음부터 다시 설치**한다 | step2.2 |
> | 바탕 이미지가 **공식 기본판**(컴파일러 등 포함)이고, web은 빌드 도구(Node · 부품)가 **실행 이미지에 그대로 남는다** (한 단계) | step2.3 |
> | `.dockerignore`는 **꼭 빼야 할 것만** 뺀다 (테스트 코드 · 문서는 이미지에 들어감) | step2.3 |
> | 컨테이너를 `docker run`으로 하나씩 띄운다 | step2.4 (Compose) |

파일을 직접 열어 보려면:

```bash
cd ~/iot-cloud/iot-app
cat services/sensor-worker/Dockerfile
```

### 2.1 명령 읽는 법

```
docker build -f services/sensor-worker/Dockerfile -t iot-sensor-worker:step2 .
             └─ 이 레시피로 ─────────────────┘  └─ 이 이름:꼬리표로 ──┘ └ 이 폴더의 파일을 재료로
```

- 꼬리표 `step2`는 "step2 때 만든 것"이라는 표시다. `latest`는 쓰지 않는다 (무엇이 들어 있는지 알 수 없어서).
- 맨 끝의 **`.`(점)을 빠뜨리면 안 된다.** "지금 폴더"라는 뜻이다.

### 2.2 이미지 5개 만들기

상자 하나씩 붙여 넣고, 끝날 때마다 성공인지 본다. **처음에는** 바탕 이미지(Python 약 400MB, Node 약 400MB, 압축 기준)를 내려받느라 처음 하나가 3~5분 걸린다.

**① 로컬 도구 (브리지 + 확인 도구)**

```bash
cd ~/iot-cloud/iot-app
docker build -f local/Dockerfile -t iot-local:step2 .
```

**② sensor-worker**

```bash
cd ~/iot-cloud/iot-app
docker build -f services/sensor-worker/Dockerfile -t iot-sensor-worker:step2 .
```

이렇게 보이면 성공 — 맨 위 **`FINISHED`**, 맨 아래 **`naming to docker.io/library/iot-sensor-worker:step2`** (다른 이미지도 이름만 다르고 모양은 같다):

![이미지 만들기](images/runbook2/s-build.png)

**③ dashboard-api**

```bash
cd ~/iot-cloud/iot-app
docker build -f services/dashboard-api/Dockerfile -t iot-dashboard-api:step2 .
```

**④ 시뮬레이터**

```bash
cd ~/iot-cloud/iot-app
docker build -f simulator/Dockerfile -t iot-simulator:step2 .
```

**⑤ web (화면)** — 화면 파일을 만드는 단계(`npm run build`)가 있어서 가장 오래 걸린다 (2~4분)

```bash
cd ~/iot-cloud/iot-app
docker build -f services/web/Dockerfile -t iot-web:step2 .
```

빨간 `ERROR`가 나오면 [P6](#p6-docker-build가-error로-끝남).

> 5개를 한 번에 만들고 싶으면 `bash docker/build.sh` 한 줄로도 된다 (같은 명령 5개를 차례로 실행).

### 2.3 만든 이미지 확인

```bash
docker image ls --filter reference='iot-*:step2'
```

이렇게 보이면 성공 — **5줄**:

![이미지 목록](images/runbook2/s-images.png)

| 칸 | 뜻 |
|---|---|
| DISK USAGE | 내 컴퓨터에 풀어 놓은 크기 |
| CONTENT SIZE | 레지스트리에서 내려받을 때의 크기 (압축) |

하나에 1.6 ~ 1.8GB로 **크다.** 바탕 이미지가 공식 기본판(`python:3.12`, `node:22`, 컴파일러 등 포함)이고, web에는 빌드 도구가 그대로 남아 있어서다. 일부러 이렇게 두었다. step2.3에서 줄이고 전후를 비교한다.

> 이 Dockerfile들은 일부러 **가장 단순하게** 썼다. 코드 한 줄만 고쳐도 부품을 처음부터 다시 설치하고, 크기도 크다. 이걸 고치는 게 다음 단계 step2.2(빌드 속도) · step2.3(크기)다 ([단계별 계획](roadmap.md)).

→ **완료 기준 2번**

### 2.4 이미지에 무엇이 들어갔나 (.dockerignore)

`docker build` 맨 끝의 `.`은 "이 폴더를 재료로 보낸다"는 뜻이다. 그런데 이 폴더에는 **이미지에 절대 들어가면 안 되는 것**도 있다. **`.dockerignore`** 파일에 적은 것은 재료에서 빠진다.

step2에서는 **꼭 빼야 할 것만** 뺀다 (테스트 코드 · 문서까지 넓게 빼고 크기를 비교하는 것은 step2.3):

| 뺀 것 (`.dockerignore`) | 왜 |
|---|---|
| `*.pem`, `*.key`, `*.crt`, `certs`, `.env`, `.env.*` | **비밀 정보.** 이미지에 들어가 레지스트리에 올라가면 누구나 꺼내 볼 수 있다 |
| `.git` | 레포의 모든 기록. 필요 없고 크다 |
| `.venv`, `node_modules` | 내 컴퓨터(step1)에 설치한 부품. 이미지 안에서 새로 설치하므로 섞이면 안 된다 |

확인: 일부러 가짜 인증서 파일을 하나 만들고, 이미지를 만들어 안을 들여다본 뒤, 둘 다 지운다. 상자를 **통째로** 붙여 넣는다:

```bash
cd ~/iot-cloud/iot-app
touch services/sensor-worker/fake-secret.pem
ls services/sensor-worker
docker build -q -f services/sensor-worker/Dockerfile -t ignore-check:step2 .
docker run --rm --entrypoint ls ignore-check:step2 /app
rm services/sensor-worker/fake-secret.pem
docker image rm ignore-check:step2
```

이렇게 보이면 성공 — 소스 폴더에는 있는 **`fake-secret.pem`이 이미지 안에는 없다**:

![이미지에 들어간 파일](images/runbook2/b-ignore.png)

> `--entrypoint ls`: 이미지에 정해진 실행 명령(CMD) 대신 `ls`를 실행해 이미지 안을 들여다본다. `--rm`이라 보고 나면 지워진다.
> 이미지 안에 `tests`, `README.md`, `Dockerfile` 등이 **아직 들어 있는 것**도 보인다. 실행에는 필요 없는 파일이다. 이것을 빼는 것은 step2.3에서 한다.

→ **완료 기준 11번**

---

## 3. 컨테이너 띄우기

**순서가 중요하다.** 기반(네트워크 → 접수 창구 · 대기 줄 · 장부 · 알림) → 큐 · 장부 만들기 → 우리 프로그램 → 시뮬레이터.

### 3.0 시작 전

Ubuntu를 새로 열었으면 Docker 엔진부터 켠다 (이미 켜져 있어도 괜찮다):

```bash
sudo service docker start
```

### 3.1 네트워크 만들기

컨테이너들이 서로 **이름으로** 찾을 수 있게 울타리를 만든다.

```bash
docker network create iot-net
```

![네트워크 만들기](images/runbook2/r-net.png)

### 3.2 mosquitto (센서 값 접수 창구)

```bash
docker run -d --name mosquitto --network iot-net -p 1883:1883 eclipse-mosquitto:2.0.20 mosquitto -c /mosquitto-no-auth.conf
sleep 2
docker logs mosquitto
```

이렇게 보이면 성공 — **`mosquitto version 2.0.20 running`**:

![mosquitto](images/runbook2/r-mq.png)

`docker run` 옵션 읽는 법:

| 옵션 | 뜻 |
|---|---|
| `-d` | 뒤에서 돌게 한다 (터미널을 붙잡지 않음) |
| `--name mosquitto` | 컨테이너 이름. 다른 컨테이너가 이 이름으로 찾아온다 |
| `--network iot-net` | 3.1에서 만든 울타리 안에 넣는다 |
| `-p 1883:1883` | 내 컴퓨터의 1883번 통로를 컨테이너의 1883번에 연결 (`내 컴퓨터:컨테이너`) |
| `eclipse-mosquitto:2.0.20` | 쓸 이미지. 내 컴퓨터에 없으면 자동으로 내려받는다 |
| 그 뒤 (`mosquitto -c ...`) | 컨테이너 안에서 실행할 명령. 여기서는 "로그인 없이 받기" 설정 |

### 3.3 장부 · 대기 줄 · 알림 (AWS 대역 3개)

아래 상자를 **통째로** 붙여 넣는다. 처음에는 이미지를 내려받느라 1~2분 걸린다.

```bash
docker run -d --name dynamodb --network iot-net amazon/dynamodb-local:2.5.4 -jar DynamoDBLocal.jar -inMemory -sharedDb
docker run -d --name elasticmq --network iot-net softwaremill/elasticmq-native:1.6.11 -Dnode-address.host=elasticmq
docker run -d --name moto --network iot-net motoserver/moto:5.1.4
sleep 3
docker ps
```

이렇게 보이면 성공 — `docker ps`에 **4줄**, STATUS가 모두 **`Up`**:

![인프라 컨테이너](images/runbook2/r-infra.png)

> 이 3개는 `-p`가 없다. 내 컴퓨터에서 직접 들어갈 일이 없고, 같은 울타리 안의 컨테이너만 쓰면 되기 때문이다.
> `-inMemory`: 장부를 메모리에만 둔다 → **컨테이너를 끄면 장부가 사라진다** (5.4에서 직접 확인).

### 3.4 도구 컨테이너 + 대기 줄 · 장부 만들기

`tools`는 확인 도구(`show.py` 등)를 담은 컨테이너다. 아무 일도 안 하고 기다리게 띄워 두고(`sleep infinity`), 필요할 때 `docker exec tools ...`로 그 안에서 명령을 실행한다.

```bash
cd ~/iot-cloud/iot-app
docker run -d --name tools --network iot-net --env-file docker/env.docker iot-local:step2 sleep infinity
sleep 5
docker exec tools python local/init_aws.py
```

이렇게 보이면 성공 — **`새로 만듦 6개`**, **`새로 넣음 3건`**:

![도구 + 초기화](images/runbook2/r-tools.png)

> `--env-file docker/env.docker`: step1의 `source local/env.local.sh` 역할. 접속 주소가 `localhost`가 아니라 **컨테이너 이름**(`http://dynamodb:8000` 등)으로 적혀 있다.
> `cd ~/iot-cloud/iot-app`가 필요한 이유: `docker/env.docker`를 이 폴더 기준으로 찾기 때문이다.

`Could not connect to the endpoint URL`이 나오면 3.3의 컨테이너가 아직 준비 중이다. 5초 뒤 `docker exec tools python local/init_aws.py`만 다시 붙여 넣는다.

### 3.5 브리지 (= IoT Rule)

```bash
cd ~/iot-cloud/iot-app
docker run -d --name bridge --network iot-net --env-file docker/env.docker iot-local:step2
sleep 3
docker logs bridge
```

이렇게 보이면 성공 — **`구독 시작 ... (브로커 mosquitto:1883) → SQS http://elasticmq:9324/...`**:

![브리지](images/runbook2/r-bridge.png)

> `tools`와 같은 이미지(`iot-local:step2`)지만, 뒤에 명령을 안 붙였으므로 이미지에 정해 둔 기본 명령(브리지 실행)이 돈다.
> 컨테이너 로그의 시각은 **UTC**(한국보다 9시간 느림)다.

### 3.6 sensor-worker

```bash
cd ~/iot-cloud/iot-app
docker run -d --name sensor-worker --network iot-net --env-file docker/env.docker -p 8081:8081 iot-sensor-worker:step2
sleep 3
docker logs sensor-worker
```

이렇게 보이면 성공 — **`시작: 큐 http://elasticmq:9324/...`**:

![worker](images/runbook2/r-worker.png)

`시작 실패`가 보이면 [P7](#p7-worker나-브리지가-시작-실패로-꺼짐).

### 3.7 dashboard-api

```bash
cd ~/iot-cloud/iot-app
docker run -d --name dashboard-api --network iot-net --env-file docker/env.docker -p 8000:8000 iot-dashboard-api:step2
sleep 3
docker logs dashboard-api
```

이렇게 보이면 성공 — **`Uvicorn running on http://0.0.0.0:8000`**:

![dashboard-api](images/runbook2/r-api.png)

### 3.8 web (화면)

```bash
docker run -d --name web --network iot-net -p 8080:80 iot-web:step2
sleep 2
curl -s -o /dev/null -w 'web %{http_code}\n' localhost:8080
```

이렇게 보이면 성공 — **`web 200`**:

![web](images/runbook2/r-web.png)

> web 컨테이너 안의 Vite 미리보기 서버가 빌드한 화면 파일(`dist`)을 주고, 주소가 `/api/`로 시작하는 요청은 `dashboard-api` 컨테이너로 넘긴다 (설정: `services/web/vite.config.js`의 `preview.proxy`, 주소는 이미지의 `API_URL`). 미리보기 서버는 개발용 도구라, step2.3에서 운영용 웹 서버(nginx)로 바꾼다.

**Windows의 Chrome이나 Edge**를 열고 주소창에 입력한다 (step1의 5173이 아니라 **8080**):

```
http://localhost:8080
```

아직 센서를 안 켰으므로 이렇게 보이면 성공:

![센서 켜기 전 화면](images/runbook2/web-empty.png)

### 3.9 T2: 시뮬레이터

`Ctrl` + `Shift` + `T`로 **새 탭(T2)** 을 열고 붙여 넣는다:

```bash
cd ~/iot-cloud/iot-app
docker run -it --rm --name simulator --network iot-net --env-file docker/env.docker iot-simulator:step2
```

**`MQTT 연결됨: mosquitto:1883`** 과 **`시작: 센서 6개, 주기 5.0초`** 가 나오면 이 탭에 `list`를 **입력하고 Enter**:

```
list
```

이렇게 보이면 성공:

![시뮬레이터](images/runbook2/r-sim.png)

| 옵션 | 뜻 |
|---|---|
| `-it` | 이 터미널과 연결해서 내가 입력할 수 있게 한다 (`-d` 대신) |
| `--rm` | 끝나면(`quit`) 컨테이너를 자동으로 지운다 |

> **T2는 명령 입력 창이다.** 4장의 `set ...`, `drop ...`은 여기에 입력한다. 이 탭은 닫지 않는다 (닫으면 시뮬레이터가 꺼진다).

### 3.10 처음부터 끝까지 확인

10초 기다린 뒤 **T1** 으로 돌아가 붙여 넣는다:

```bash
docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
curl -s localhost:8081/healthz; echo
curl -s localhost:8000/healthz; echo
docker exec tools python local/sqs_tool.py stats
docker exec tools python local/show.py state
curl -s localhost:8081/metrics | grep -E '^sensor_worker_(messages|failures)_total'
```

이렇게 보이면 성공:

![전체 확인](images/runbook2/r-check.png)

| 확인할 것 | 성공 기준 |
|---|---|
| `docker ps` | **10줄**, 모두 `Up` |
| `ok`, `{"status":"ok"}` | worker · API가 살아 있다 |
| `iot-ingest-queue 대기 0`, `iot-ingest-dlq 대기 0` | 밀린 값 · 실패한 값 없음 |
| 센서 6줄 `ok` | 6개 모두 정상, 몇 초 전에 받음 |
| `failures_total 0.0` | 처리 실패 없음 |

브라우저 (30초쯤 뒤):

![모두 정상](images/runbook2/web-normal.png)

화면 각 부분의 뜻은 [step1 안내서 2.7](step1-runbook.md#27-t7-처음부터-끝까지-이어졌는지-확인)과 같다. → **완료 기준 3번, 4번**

**컨테이너 상태 (HEALTHCHECK)** — worker · API · web은 Dockerfile의 `HEALTHCHECK`로 Docker가 30초마다 스스로 상태를 검사한다:

```bash
docker ps --format 'table {{.Names}}\t{{.Status}}'
docker inspect --format '{{.State.Health.Status}}' sensor-worker dashboard-api web
```

이렇게 보이면 성공 — 세 컨테이너가 **`(healthy)`**:

![컨테이너 상태](images/runbook2/r-health.png)

| 상태 | 뜻 |
|---|---|
| `(health: starting)` | 막 켜져서 아직 검사 전 (처음 10초 + 첫 검사까지) |
| `(healthy)` | 검사 통과 |
| `(unhealthy)` | 3번 연속 실패. worker는 90초 넘게 대기 줄을 못 읽었다는 뜻 → [P12](#p12-컨테이너가-unhealthy) |

→ **완료 기준 12번**

---

## 4. 기능 하나씩 확인하기 (시나리오 9개)

### 4.0 확인하는 방법

1. **T2(시뮬레이터)** 에 시나리오 명령을 **입력하고 Enter**
2. 적힌 시간만큼 **기다린다**
3. **T1** 에 확인 명령을 붙여 넣고, **브라우저**를 본다

![T2에 명령 입력](images/runbook2/sc-t2.png)

step1과 달라진 점은 **확인 명령 앞에 `docker exec tools`가 붙는 것**뿐이다 (도구가 tools 컨테이너 안에 있으니까).

센서 이름: `temp-r01-01` `humidity-r01-01` `power-r01-01` `temp-r02-01` `humidity-r02-01` `power-r02-01`
알림 기준: 온도 경고 30 · 위험 33 / 습도 경고 ≤30 또는 ≥70 · 위험 ≤20 또는 ≥78 / 전력 경고 6 · 위험 7
알림은 `show.py alerts`로 꺼내 본다. **한 번 꺼낸 알림은 지워진다.**

### S1. 한 번 튄 값은 알림 없음 (spike)

**T2** 에 입력:

```
set temp-r01-01 spike
```

**12초** 뒤 **T1**:

```bash
docker exec tools python local/show.py alerts
```

이렇게 보이면 성공 — **`알림 0건`**:

![S1](images/runbook2/sc-s1.png)

### S2. 계속 높으면 위험 알림, 되돌리면 복구 알림 (sustained)

**T2** 에 입력:

```
set temp-r01-01 sustained
```

**9초** 뒤 **T1**:

```bash
docker exec tools python local/show.py state
```

![S2 9초 뒤](images/runbook2/sc-s2a.png)

`temp-r01-01`이 **`crit  ok  2`** = 수준은 위험, 아직 2번째라 알림은 안 갔다.

**9초 더** 뒤 **T1**:

```bash
docker exec tools python local/show.py alerts
```

이렇게 보이면 성공 — **`[CRIT] temp-r01-01`**:

![S2 위험 알림](images/runbook2/sc-s2b.png)

![위험 화면](images/runbook2/web-crit.png)

**T2** 에 입력 (되돌리기):

```
set temp-r01-01 normal
```

**7초** 뒤 **T1**:

```bash
docker exec tools python local/show.py alerts
docker exec tools python local/show.py anomalies
```

이렇게 보이면 성공 — **`[RESOLVED]`**, 이상징후에 **`opened`** 와 **`resolved`**:

![S2 복구](images/runbook2/sc-s2c.png)

![복구 표시](images/runbook2/web-resolved.png)

### S3. 5분 안에 또 생기면 알림 생략

**S2를 끝내고 5분이 지나기 전에** **T2** 에 입력:

```
set temp-r01-01 sustained
```

**20초** 뒤 **T1**:

```bash
docker exec tools python local/show.py alerts
docker exec tools python local/show.py anomalies
```

이렇게 보이면 성공 — 알림 **`0건`**, 맨 아래 **`알림=생략(중복 방지)`**:

![S3](images/runbook2/sc-s3.png)

![알림 생략](images/runbook2/web-dedup.png)

**T2** 에 입력 (되돌리기):

```
set temp-r01-01 normal
```

### S4. 서서히 오르면 경고 → 위험 (drift)

**T2** 에 입력:

```
set temp-r02-01 drift
```

1분쯤 뒤 경고, 1분 30초쯤 뒤 위험이 된다. **기다리는 동안 S5, S6, S7을 먼저 해도 된다.**

**1분 40초** 뒤 **T1**:

```bash
docker exec tools python local/show.py alerts
```

이렇게 보이면 성공 — **`[WARN]`** 다음 **`[CRIT]` ... 더 나빠져**:

![S4](images/runbook2/sc-s4.png)

![drift 화면](images/runbook2/web-drift.png)

**T2** 에 입력 (계속 오르므로 꼭 되돌린다):

```
set temp-r02-01 normal
```

### S5. 잘못된 메시지 거르기 (invalid)

**T2** 에 입력:

```
set power-r01-01 invalid
```

**35초** 뒤 **T2** 에 입력:

```
set power-r01-01 normal
```

**T1**:

```bash
docker exec bridge cat out/iot-rule-errors.jsonl
curl -s localhost:8081/metrics | grep -E '^invalid_messages_total'
```

이렇게 보이면 성공 — **`JSONParseError`** 1줄, 이유별 숫자 5줄 (모두 1 이상):

![S5](images/runbook2/sc-s5.png)

> 브리지가 걸러 낸 기록 파일은 **bridge 컨테이너 안**에 있다. 그래서 `docker exec bridge cat ...`로 그 안의 파일을 본다.

### S6. 중복 · 순서가 뒤바뀐 메시지

**T2** 에 두 줄을 차례로 입력:

```
set humidity-r01-01 duplicate
```
```
set power-r02-01 out_of_order
```

**20초** 뒤 **T2** 에 두 줄:

```
set humidity-r01-01 normal
```
```
set power-r02-01 normal
```

**T1**:

```bash
curl -s localhost:8081/metrics | grep -E '^sensor_worker_messages_total'
docker exec tools python local/show.py state
```

이렇게 보이면 성공 — **`duplicate`**, **`stale`** 이 0보다 크고, 센서 6줄 모두 `ok`:

![S6](images/runbook2/sc-s6.png)

### S7. 한꺼번에 많이 (burst)

**T1** 에서 지금 처리 건수를 본다:

```bash
curl -s localhost:8081/metrics | grep 'messages_total{result="processed"'
```

**T2** 에 입력:

```
set power-r02-01 burst
```

**6초** 뒤 **T2** 에 입력:

```
set power-r02-01 normal
```

**T1**:

```bash
curl -s localhost:8081/metrics | grep 'messages_total{result="processed"'
docker exec tools python local/sqs_tool.py stats
```

이렇게 보이면 성공 — 처리 건수가 **50 넘게** 늘고, 대기 줄은 **0**:

![S7](images/runbook2/sc-s7.png)

### S8. 센서 하나가 끊김 (drop)

**T2** 에 입력:

```
drop humidity-r02-01
```

**20초** 뒤 **T1**:

```bash
docker exec tools python local/check_sensors.py
```

![S8 20초](images/runbook2/sc-s8a.png)

`humidity-r02-01 stale`(지연)이면 성공:

![지연](images/runbook2/web-stale.png)

**1분** 더 뒤 **T1**:

```bash
docker exec tools python local/check_sensors.py
```

![S8 1분 뒤](images/runbook2/sc-s8.png)

`humidity-r02-01 offline`(응답 없음)이면 성공:

![응답 없음](images/runbook2/web-offline.png)

**T2** 에 입력 (되돌리기):

```
resume humidity-r02-01
```

### S9. 센서 전부가 끊김

**T2** 에 입력:

```
drop all
```

**1분 10초** 뒤 **T1**:

```bash
docker exec tools python local/check_sensors.py summary
```

이렇게 보이면 성공 — **`'offline': 6`**, **`'pipeline_down': True`**:

![S9](images/runbook2/sc-s9.png)

![수집 경로 장애](images/runbook2/web-pipeline.png)

**T2** 에 두 줄 (모두 되돌리기):

```
resume all
```
```
set all normal
```

10초 뒤 화면이 "센서 6개 모두 정상입니다"로 돌아오면 끝. → **완료 기준 5번**

### 4.10 자동 검증: 시나리오 16개를 한 번에

step1과 **같은 시나리오(TC-01 ~ TC-16), 같은 기대 결과**를 같은 프로그램(`python -m sim.verify`)으로 확인한다. 다른 점은 시뮬레이터 이미지 안에서 돌린다는 것뿐이다 ([테스트 시나리오 3장](test-scenarios.md#3-단계별-실행-방법)).

자동 검증이 센서 역할을 하므로 **T2** 에서 시뮬레이터를 먼저 끈다:

```
quit
```

`$`가 나오면 **같은 T2** 에 붙여 넣는다:

```bash
cd ~/iot-cloud/iot-app
docker run --rm --name verify --network iot-net --env-file docker/env.docker iot-simulator:step2 python -m sim.verify
```

약 4분 걸린다 (최근 5분 안에 알림이 있었으면 그만큼 기다렸다가 시작). 이렇게 보이면 성공 — 맨 아래 **`결과: 16개 중 16개 통과`**:

![자동 검증 결과 (step2)](images/runbook2/sc-verify.png)

`dashboard-api(http://dashboard-api:8000)` 주소가 step1(`localhost:8000`)과 다른 것은 컨테이너끼리는 이름으로 부르기 때문이다 (`docker/env.docker`의 `DASHBOARD_API_URL`).
`[FAIL]`이 있으면 [step1 P15](step1-runbook.md#p15-자동-검증에-fail이-있다)와 같은 방법으로 찾는다 (T3 · T4 대신 `docker logs sensor-worker` · `docker logs dashboard-api`). → **완료 기준 10번**

끝나면 **T2** 에서 시뮬레이터를 다시 켠다:

```bash
cd ~/iot-cloud/iot-app
docker run -it --rm --name simulator --network iot-net --env-file docker/env.docker iot-simulator:step2
```

> 레포를 `git pull`로 새로 받았다면 시뮬레이터 이미지를 다시 만들어야 `sim.verify`가 들어 있다 ([2.2 ④](#22-이미지-5개-만들기)).

API 설명서도 web을 거쳐 열린다: `http://localhost:8080/api/docs`

![API 설명서](images/runbook2/api-docs.png)

---

## 5. Docker 다뤄 보기

컨테이너를 직접 멈추고 켜 보면서, step3(Kubernetes)에서 자주 만날 상황을 미리 겪어 본다. 모두 **T1**에서 한다. 시뮬레이터(T2)는 켜 둔다.

### 5.1 로그 보기

```bash
docker logs --tail 5 sensor-worker
```

![로그](images/runbook2/d-logs.png)

| 명령 | 뜻 |
|---|---|
| `docker logs 이름` | 그 컨테이너가 지금까지 찍은 로그 전부 |
| `docker logs --tail 5 이름` | 마지막 5줄만 |
| `docker logs -f 이름` | 새로 찍히는 로그를 계속 보여 줌. **`Ctrl` + `C`로 보기만 멈춘다** (컨테이너는 계속 돈다) |

### 5.2 네트워크 안에 누가 있나

```bash
docker network inspect iot-net --format '{{range .Containers}}{{.Name}} {{end}}'
```

![네트워크](images/runbook2/d-net.png)

이 10개가 서로 이름으로 부를 수 있다. 순서는 매번 다르다.

### 5.3 worker를 잠깐 멈추면

worker가 죽어도 센서 값은 **대기 줄에 쌓여 있다가**, worker가 돌아오면 처리된다. 이게 대기 줄(SQS)을 두는 이유다.

```bash
docker stop sensor-worker
sleep 20
docker ps -a --filter name=sensor-worker --format 'table {{.Names}}\t{{.Status}}'
docker exec tools python local/sqs_tool.py stats
```

`Exited`(멈춤)와 **`대기 20~30`** 이 보이면 다음 상자:

```bash
docker start sensor-worker
sleep 8
docker exec tools python local/sqs_tool.py stats
```

**`대기 0`** 으로 돌아오면 성공:

![worker 멈춤과 재개](images/runbook2/d-stop.png)

> `docker stop`은 끄기만 하고 지우지 않는다. 그래서 `docker start`로 같은 컨테이너를 다시 켤 수 있다. `docker ps`는 켜진 것만, `docker ps -a`는 꺼진 것까지 보여 준다.

→ **완료 기준 6번**

### 5.4 dynamodb를 다시 켜면 (데이터가 사라지는 경우)

```bash
docker restart dynamodb
sleep 10
curl -s -o /dev/null -w 'api %{http_code}\n' localhost:8000/api/sensors
docker logs --tail 1 dashboard-api
docker logs --tail 1 sensor-worker
```

이렇게 보이면 예상대로다 — **`api 500`**, **`ResourceNotFoundException`** (테이블이 없음):

![dynamodb 재시작](images/runbook2/e-restart.png)

브라우저 오른쪽 위에도 빨간 글자가 뜬다 (화면을 새로 열면 빨간 띠):

![API 연결 실패](images/runbook2/web-ddb-down.png)

`-inMemory`로 띄웠기 때문에 컨테이너가 다시 켜지면 장부가 비어 있다. **장부만 다시 만들면 된다** (다른 컨테이너는 그대로):

```bash
docker exec tools python local/init_aws.py
sleep 10
docker exec tools python local/show.py state
```

이렇게 보이면 성공 — **`새로 만듦 6개`**, 센서 6줄:

![다시 만들기](images/runbook2/e-fix.png)

> 그동안 기록된 이력과 이상징후는 사라졌다 (화면 그래프가 처음부터 다시 그려진다). 진짜 AWS의 DynamoDB는 꺼지지 않으므로 연습 환경에서만 생기는 일이다.
> 장부가 없던 동안 worker가 처리에 실패한 값은 대기 줄에 남았다가 **30초 뒤 다시 처리된다** (`sqs_tool.py stats`의 `처리중` 숫자가 잠깐 보였다가 0이 된다). 3번 연속 실패한 값만 DLQ로 간다.

같은 이유로 **elasticmq · moto를 다시 켰을 때도** `docker exec tools python local/init_aws.py` 한 줄이면 된다.

→ **완료 기준 7번**

---

## 6. 끄기와 다시 켜기

### 6.1 모두 끄고 지우기

**T2** 에서 시뮬레이터를 끈다 (`--rm`이라 꺼지면서 지워진다):

```
quit
```

**T1** 에서 나머지 9개와 네트워크를 지운다:

```bash
cd ~/iot-cloud/iot-app
bash docker/down.sh
```

이렇게 보이면 성공 — 지운 이름들과 **`모두 지움`**:

![down](images/runbook2/f-down.png)

> `docker/down.sh` 안에는 `docker rm -f 이름 ...`(강제로 끄고 지우기)과 `docker network rm iot-net`이 들어 있다.
> **이미지는 지우지 않는다.** 다음에 다시 만들 필요 없이 바로 띄울 수 있다.

### 6.2 한 번에 다시 띄우기

3.1~3.8을 스크립트 한 줄로 한다:

```bash
cd ~/iot-cloud/iot-app
bash docker/up.sh
```

이렇게 보이면 성공 — **`새로 만듦 6개`** 와 컨테이너 9개 `Up`:

![up](images/runbook2/f-up.png)

`아직 준비 중... (1)` 같은 줄이 한두 번 보일 수 있다. 장부 컨테이너가 뜨기를 기다리는 것이라 정상이다.

시뮬레이터는 [3.9](#39-t2-시뮬레이터)처럼 **T2** 에서 띄운다:

```bash
cd ~/iot-cloud/iot-app
docker run -it --rm --name simulator --network iot-net --env-file docker/env.docker iot-simulator:step2
```

30초 뒤 브라우저(`localhost:8080`)가 "센서 6개 모두 정상입니다"이면 → **완료 기준 8번**

### 6.3 코드를 고쳤을 때

이미지는 만든 순간의 코드를 담고 있다. **코드를 고치거나 `git pull`로 받은 뒤에는 이미지를 다시 만들고, 컨테이너를 지웠다가 다시 띄워야** 바뀐 코드가 돈다.
예: sensor-worker를 고쳤을 때

```bash
cd ~/iot-cloud/iot-app
docker build -f services/sensor-worker/Dockerfile -t iot-sensor-worker:step2 .
docker rm -f sensor-worker
docker run -d --name sensor-worker --network iot-net --env-file docker/env.docker -p 8081:8081 iot-sensor-worker:step2
sleep 3
docker logs sensor-worker
```

무엇을 고쳤는지 모르겠으면 전부 다시 하면 된다:

```bash
cd ~/iot-cloud/iot-app
bash docker/down.sh
bash docker/build.sh
bash docker/up.sh
```

(그다음 T2에서 시뮬레이터)

### 6.4 컴퓨터를 껐다 켰을 때

Ubuntu를 다시 열면 Docker 엔진이 꺼져 있다. 컨테이너도 모두 멈춰 있고, 장부 · 대기 줄 내용은 사라져 있다. 깨끗하게 다시 시작한다:

```bash
sudo service docker start
cd ~/iot-cloud/iot-app
bash docker/down.sh
bash docker/up.sh
```

(그다음 T2에서 시뮬레이터)

---

## 7. 이미지 배포 (레지스트리에 올리기)

지금까지 만든 이미지는 **내 컴퓨터에만** 있다. step3(EC2 위 Kubernetes) · step4(EKS)에서 쓰려면 다른 컴퓨터가 받아 갈 수 있는 **레지스트리**(이미지 창고)에 올려야 한다.

### 7.1 레지스트리 · 태그 · 플랫폼

![이미지 배포 흐름](images/runbook2/registry.png)

| 말 | 뜻 | 이 프로젝트 |
|---|---|---|
| 레지스트리 | 이미지를 올려 두는 창고 | 연습: 내 컴퓨터의 `localhost:5001` / 진짜: **Docker Hub** `goungbast251` (public) / 선택: GitHub `ghcr.io/goungbast251` / AWS ECR (예정) |
| 이미지 전체 이름 | `레지스트리/이름:태그` | `goungbast251/iot-sensor-worker:step2` (Docker Hub는 `docker.io/`를 생략) |
| 태그 | 같은 이미지에 붙이는 이름표. 여러 개 붙일 수 있다 | `step2` (이 단계 최신) + `step2-<커밋 7자리>` (어느 코드로 만들었는지 고정). `latest`는 쓰지 않는다 |
| 플랫폼 | 이미지가 어떤 CPU에서 도는지 | **`linux/amd64`** = EKS 노드(x86_64)용. 노트북이 ARM이어도 이 형식으로 만들어 올린다 |

이 장의 명령은 모두 `docker/push.sh`가 한다. 이미지 하나에 대해 하는 일은 이것이다 (예: sensor-worker):

```
docker buildx build --platform linux/amd64 -f services/sensor-worker/Dockerfile \
  -t goungbast251/iot-sensor-worker:step2 \
  -t goungbast251/iot-sensor-worker:step2-$(git rev-parse --short HEAD) \
  --push .
```

| 부분 | 뜻 |
|---|---|
| `buildx build` | 플랫폼을 고를 수 있는 빌드 명령 (Docker에 들어 있음) |
| `--platform linux/amd64` | amd64용으로 만든다 |
| `-t … -t …` | 태그 2개를 한 번에 붙인다 |
| `--push` | 만들자마자 레지스트리에 올린다 |

### 7.2 연습: 내 컴퓨터 안의 레지스트리에 올리기

GitHub 계정 없이 먼저 연습한다. 레지스트리 프로그램도 이미지로 있어서 컨테이너 하나로 띄울 수 있다.

```bash
docker run -d --name registry -p 5001:5000 registry:2.8.3
```

긴 글자 한 줄(컨테이너 ID)이 나오면 된다. 이제 이미지 5개를 amd64로 만들어 올린다 (이미지가 커서 몇 분 걸린다):

```bash
cd ~/iot-cloud/iot-app
bash docker/push.sh localhost:5001
```

이렇게 보이면 성공 — 맨 아래 5줄에 모두 **`linux/amd64`**:

![레지스트리에 올리기](images/runbook2/p-push.png)

`unknown/unknown`은 이미지와 함께 올라가는 빌드 기록(어디서 어떻게 만들었는지 증명)이라 무시한다.

올라간 이미지 하나를 자세히 본다:

```bash
docker buildx imagetools inspect localhost:5001/iot-sensor-worker:step2
```

![올라간 이미지 확인](images/runbook2/p-inspect.png)

레지스트리 안 목록과 태그도 볼 수 있다:

```bash
curl -s localhost:5001/v2/_catalog; echo
curl -s localhost:5001/v2/iot-sensor-worker/tags/list; echo
```

![레지스트리 목록](images/runbook2/p-catalog.png)

### 7.3 레지스트리에서 받아서 띄우고 시나리오 확인

올린 이미지가 정말 쓸 수 있는지, **레지스트리에서 받은 이미지로** 전체를 다시 띄워 자동 검증까지 한다. T2의 시뮬레이터가 켜져 있으면 먼저 `quit`.

```bash
cd ~/iot-cloud/iot-app
bash docker/down.sh
docker image rm $(docker images --format '{{.Repository}}:{{.Tag}}' | grep '^localhost:5001/')
IMAGE_PREFIX=localhost:5001/ bash docker/up.sh
```

두 번째 줄은 내 컴퓨터에 남은 `localhost:5001/…` 이름표를 지워서, 다음 줄이 **레지스트리에서 새로 받아 오게** 한다 (`requires at least 1 argument`가 나오면 지울 게 없다는 뜻이라 무시). `IMAGE_PREFIX`는 `up.sh`가 쓸 이미지 이름 앞부분이다.

이렇게 보이면 성공 — **`Unable to find image ... locally`** 뒤 **`Downloaded newer image`** (= 레지스트리에서 받아 옴):

![레지스트리 이미지로 띄우기](images/runbook2/p-up-reg.png)

자동 검증도 레지스트리의 시뮬레이터 이미지로 한다 (약 4분):

```bash
cd ~/iot-cloud/iot-app
docker run --rm --name verify --network iot-net --env-file docker/env.docker localhost:5001/iot-simulator:step2 python -m sim.verify
```

![레지스트리 이미지로 자동 검증](images/runbook2/p-verify-reg.png)

**16개 중 16개 통과**면 레지스트리에 올린 이미지가 그대로 동작한다는 뜻이다. (연습. Docker Hub로 하는 것은 7.4 ⑤)

### 7.4 진짜 배포: Docker Hub에 올리기

7.2 · 7.3과 같은 일을 인터넷의 레지스트리 **Docker Hub**에 한다. 계정 `goungbast251`(https://hub.docker.com/repositories/goungbast251)을 쓴다. 이미지 전체 이름은 `goungbast251/iot-sensor-worker:step2`처럼 된다 (`docker.io/`가 앞에 생략된 것).

> 이 절의 명령은 이 문서를 만든 환경에서 Docker Hub 계정에 로그인할 수 없어 **직접 실행해 보지 못했다.** 그래서 그림 대신 나와야 할 글자를 적었다. 올리는 · 확인하는 명령은 7.2 · 7.3과 같고 주소만 다르다.

**① 액세스 토큰 만들기** (브라우저에서, 처음 한 번만)

1. https://hub.docker.com 에 로그인
2. 오른쪽 위 프로필 → **Account settings** → **Personal access tokens** → **Generate new token**
3. 이름은 아무거나(예: `iot-laptop`), 권한(Access permissions)은 **Read & Write** → **Generate**
4. 화면에 한 번만 보이는 토큰(`dckr_pat_`로 시작)을 복사해 둔다

> 비밀번호 대신 토큰을 쓰는 이유: 토큰은 권한을 좁힐 수 있고, 잃어버리면 그 토큰만 지우면 된다.

**② Docker가 Docker Hub에 로그인**:

```bash
docker login -u goungbast251
```

`Password:`가 나오면 ①의 토큰을 붙여 넣고 Enter (화면에 안 보이는 게 정상). 이렇게 나오면 성공:

```
Login Succeeded
```

(`WARNING! Your credentials are stored unencrypted ...` 한 줄이 함께 나올 수 있다. 내 컴퓨터에 로그인 정보를 저장했다는 안내다.)

**③ 이미지 5개 올리기** — 이미지가 커서(5개 합쳐 압축 약 2.2GB) 인터넷 속도에 따라 10 ~ 30분 걸린다:

```bash
cd ~/iot-cloud/iot-app
bash docker/push.sh goungbast251
```

7.2와 같은 화면이 나오고, 맨 아래 5줄이 모두 `goungbast251/iot-…:step2-<커밋>   linux/amd64 unknown/unknown`이면 성공. → **완료 기준 13번**

**④ 확인**:

```bash
docker buildx imagetools inspect goungbast251/iot-sensor-worker:step2
```

`Platform:    linux/amd64` 줄이 있으면 된다. 브라우저에서 https://hub.docker.com/repositories/goungbast251 을 열면 저장소 5개(`iot-local`, `iot-sensor-worker`, `iot-dashboard-api`, `iot-simulator`, `iot-web`)와 태그 `step2` · `step2-<커밋>`이 보인다. 계정 기본 설정이 public이면 저장소도 **public**으로 만들어져, 다른 컴퓨터 · EC2 · Kubernetes가 로그인 없이 받을 수 있다.

**⑤ (선택) Docker Hub 이미지로 띄우고 검증** — 7.3과 같은 순서. T2의 시뮬레이터가 켜져 있으면 먼저 `quit`:

```bash
cd ~/iot-cloud/iot-app
bash docker/down.sh
docker image rm $(docker images --format '{{.Repository}}:{{.Tag}}' | grep '^goungbast251/')
IMAGE_PREFIX=goungbast251/ bash docker/up.sh
docker run --rm --name verify --network iot-net --env-file docker/env.docker goungbast251/iot-simulator:step2 python -m sim.verify
```

`Downloaded newer image for goungbast251/...`가 보이고 맨 아래 **16개 중 16개 통과**면 Docker Hub의 이미지가 그대로 동작한다. → **완료 기준 14번**

> **EKS(step4)에서는** 같은 이미지를 AWS의 레지스트리(ECR)에 올려 쓸 수도 있다. 명령은 `bash docker/push.sh <ECR 주소>`로 같다 (예정).

### 7.5 (선택) GitHub 레지스트리(ghcr.io)에 올리기

Docker Hub 대신 GitHub의 레지스트리를 쓰고 싶을 때만 한다. 계정 `goungbast251`의 `ghcr.io/goungbast251`을 쓴다.

> 이 절의 명령은 이 문서를 만든 환경에서 GitHub 로그인을 할 수 없어 **직접 실행해 보지 못했다.** 그래서 그림 대신 나와야 할 글자를 적었다. 올리는 · 확인하는 명령 자체는 7.2 · 7.3과 같고 주소만 다르다.

**① GitHub CLI 준비** (step1에서 `gh`를 쓰지 않았다면):

```bash
sudo apt install -y gh
gh auth status
```

`Logged in to github.com account goungbast251`이 나오면 ②로. 아니면 로그인한다 (질문 답은 [step1 안내서 1.5 (나)](step1-runbook.md#15-레포프로젝트-파일-받기) 표와 같다):

```bash
gh auth login
```

**② 레지스트리에 올릴 권한 받기** — 브라우저가 열리면 화면의 8자리 코드를 넣고 승인한다:

```bash
gh auth refresh -h github.com -s write:packages
```

**③ Docker가 ghcr.io에 로그인**:

```bash
gh auth token | docker login ghcr.io -u goungbast251 --password-stdin
```

이렇게 나오면 성공:

```
Login Succeeded
```

**④ 이미지 5개 올리기** (7.4와 같다. 주소만 `ghcr.io/goungbast251`):

```bash
cd ~/iot-cloud/iot-app
bash docker/push.sh ghcr.io/goungbast251
```

맨 아래 5줄이 모두 `ghcr.io/goungbast251/iot-…:step2-<커밋>   linux/amd64 unknown/unknown`이면 성공.

**⑤ 확인**:

```bash
docker buildx imagetools inspect ghcr.io/goungbast251/iot-sensor-worker:step2
```

`Platform:    linux/amd64` 줄이 있으면 된다. 브라우저에서 `https://github.com/goungbast251?tab=packages`를 열면 패키지 5개(`iot-local`, `iot-sensor-worker`, `iot-dashboard-api`, `iot-simulator`, `iot-web`)가 보인다.

**⑥ ghcr.io 이미지로 띄우고 검증** — 7.3과 같은 순서:

```bash
cd ~/iot-cloud/iot-app
bash docker/down.sh
docker image rm $(docker images --format '{{.Repository}}:{{.Tag}}' | grep '^ghcr.io/goungbast251/')
IMAGE_PREFIX=ghcr.io/goungbast251/ bash docker/up.sh
docker run --rm --name verify --network iot-net --env-file docker/env.docker ghcr.io/goungbast251/iot-simulator:step2 python -m sim.verify
```

> **공개 범위:** ghcr.io 패키지는 처음에 **비공개**다. 이 컴퓨터는 ③에서 로그인했으니 받을 수 있다. 다른 컴퓨터 · Kubernetes에서 받으려면 그쪽에서도 로그인(Kubernetes는 이미지 받기용 Secret)하거나, GitHub 패키지 설정에서 공개로 바꾼다.

### 7.6 연습용 레지스트리 정리

다 했으면 연습용 레지스트리를 지운다 (안의 이미지도 함께 사라진다):

```bash
docker rm -f registry
```

평소처럼 내 컴퓨터의 이미지로 띄우려면 `IMAGE_PREFIX` 없이 `bash docker/up.sh`.

---

## 8. 자동 테스트

내 컴퓨터에 Python 부품을 설치하지 않고, **일회용 Python 컨테이너** 안에서 테스트를 돌린다. 띄워 둔 컨테이너와 상관없이 언제든 할 수 있다. 1~2분 걸린다.

```bash
cd ~/iot-cloud/iot-app
docker run --rm -v "$PWD":/src:ro -w /src python:3.12 bash docker/test.sh
```

이렇게 보이면 성공 — **`8 passed`, `28 passed`, `24 passed`, `11 passed`**, `PASS` 4줄:

![자동 테스트](images/runbook2/t-tests.png)

| 옵션 | 뜻 |
|---|---|
| `--rm` | 끝나면 지운다 (일회용) |
| `-v "$PWD":/src:ro` | 지금 폴더(레포)를 컨테이너 안 `/src`에 **읽기 전용**으로 보여 준다 |
| `-w /src` | 컨테이너 안에서 `/src`에서 시작 |
| `python:3.12 bash docker/test.sh` | Python 공식 이미지에서 테스트 스크립트 실행 |

→ **완료 기준 9번**

---

## 9. 문제 해결

먼저 **무엇이 꺼져 있는지** 본다:

```bash
docker ps -a --format 'table {{.Names}}\t{{.Status}}'
```

`Exited`인 컨테이너가 있으면 그 컨테이너의 로그 마지막 줄을 본다 (예: sensor-worker):

```bash
docker logs --tail 20 sensor-worker
```

### P1. permission denied ... docker.sock

**원인:** 내 계정이 docker 그룹에 아직 안 들어갔거나, 넣은 뒤 창을 다시 열지 않았다.

**해결:**

```bash
sudo usermod -aG docker $USER
```

Ubuntu 창을 **완전히 닫고 다시 연 뒤** `docker ps`가 오류 없이 나오는지 본다.

### P2. Cannot connect to the Docker daemon

**원인:** Docker 엔진이 꺼져 있다 (Ubuntu를 새로 열면 꺼져 있다).

**해결:**

```bash
sudo service docker start
```

### P3. Conflict. The container name "/이름" is already in use

![이름 충돌](images/runbook2/x-conflict.png)

**원인:** 같은 이름의 컨테이너가 이미 있다 (꺼져 있어도 지우기 전까지는 남아 있다). 명령을 두 번 붙여 넣었거나, 앞에서 실패한 컨테이너가 남아 있는 경우다.

**해결 (하나만):** 그 컨테이너를 지우고 원래 명령을 다시 붙여 넣는다. 예: mosquitto

```bash
docker rm -f mosquitto
```

**해결 (전부):** 처음부터 다시 띄운다.

```bash
cd ~/iot-cloud/iot-app
bash docker/down.sh
bash docker/up.sh
```

`network with name iot-net already exists`는 이미 만들어져 있다는 뜻이라 **무시하고 다음으로** 가면 된다.

### P4. port is already allocated / address already in use

![포트 충돌](images/runbook2/x-port.png)

**원인:** 그 통로(1883, 8000, 8080, 8081)를 다른 것이 쓰고 있다. 대부분 **step1에서 띄운 것**이 남아 있는 경우다.

**해결:** step2 컨테이너를 모두 지우고(포트 충돌로 실패해도 컨테이너는 만들어져 남는다), step1에서 남은 것을 끈 뒤, 다시 띄운다.

```bash
cd ~/iot-cloud/iot-app
bash docker/down.sh
sudo service mosquitto stop
fuser -k 1883/tcp 8000/tcp 8080/tcp 8081/tcp ; echo 정리 끝
bash docker/up.sh
```

(그다음 T2에서 시뮬레이터. `fuser: command not found`가 나오면 `sudo apt install -y psmisc` 후 다시)

### P5. 화면에 "API 연결 실패" / 응답 500

T1에서:

```bash
docker logs --tail 1 dashboard-api
```

| 마지막 줄 | 원인 | 해결 |
|---|---|---|
| `ResourceNotFoundException` | 장부가 없다 (dynamodb를 다시 켰거나 init 안 함) | `docker exec tools python local/init_aws.py` |
| `Could not connect to the endpoint URL: "http://dynamodb:8000/..."` | dynamodb 컨테이너가 꺼짐 | `docker start dynamodb` → 5초 뒤 위 init 한 줄 |
| `No such container` | dashboard-api가 없음 | [3.7](#37-dashboard-api) 상자 |
| 화면이 아예 안 열림 (사이트에 연결할 수 없음) | web이 꺼짐, 또는 주소를 5173으로 씀 | `localhost:8080`인지 확인, `docker ps`에 web이 있는지 확인 |

### P6. docker build가 ERROR로 끝남

| 메시지 | 원인 | 해결 |
|---|---|---|
| `lstat services: no such file or directory` (또는 `lstat local` · `lstat simulator`) | 레포 맨 위 폴더가 아닌 곳에서 실행 | 상자 첫 줄 `cd ~/iot-cloud/iot-app`부터 다시 |
| `'docker buildx build' requires 1 argument` | 맨 끝 `.`(점)이 빠짐 | 상자를 통째로 다시 복사 |
| `pip install` · `npm ci` 단계에서 실패 (`Could not find a version`, `ETIMEDOUT`) | 인터넷 연결 문제 | 인터넷 확인 후 같은 명령 다시 |

### P7. worker나 브리지가 "시작 실패"로 꺼짐

```bash
docker logs --tail 5 sensor-worker
docker logs --tail 5 bridge
```

`NonExistentQueue` / `큐를 찾지 못했습니다` → 대기 줄을 만들기 전에 띄웠다. 대기 줄을 만들고 다시 켠다:

```bash
docker exec tools python local/init_aws.py
docker start sensor-worker bridge
```

### P8. 시뮬레이터가 MQTT 연결 실패

`15초 안에 mosquitto:1883에 연결하지 못했습니다` → mosquitto 컨테이너가 없거나 꺼졌다.

```bash
docker ps -a --filter name=mosquitto --format 'table {{.Names}}\t{{.Status}}'
```

없으면 [3.2](#32-mosquitto-센서-값-접수-창구), `Exited`면 `docker start mosquitto` 후 T2에서 3.9 상자를 다시.

### P9. No such container: tools

확인 명령(`docker exec tools ...`)이 이 말을 하면 tools 컨테이너가 없다. [3.4](#34-도구-컨테이너--대기-줄--장부-만들기) 상자를 다시 붙여 넣는다.

### P10. 디스크가 꽉 찼다 / 이미지가 너무 많다

이미지를 여러 번 다시 만들면 이름 없는 옛 이미지(`<none>`)가 쌓인다. 쓰지 않는 것만 지운다:

```bash
docker image prune -f
docker builder prune -f
```

### P11. 알림이 안 옴 / 화면이 안 바뀜

step1과 같다: [step1 P7](step1-runbook.md#p7-화면이-불러오는-중에서-안-바뀜--그래프가-비어-있음), [step1 P8](step1-runbook.md#p8-알림이-안-옴). 확인 명령 앞에 `docker exec tools`만 붙이면 된다.

### P12. 컨테이너가 (unhealthy)

상태 검사가 왜 실패했는지 Docker가 기록해 둔 마지막 결과를 본다 (예: sensor-worker):

```bash
docker inspect --format '{{range .State.Health.Log}}{{.ExitCode}} {{.Output}}{{println}}{{end}}' sensor-worker
docker logs --tail 20 sensor-worker
```

첫 명령은 최근 검사 결과를 한 줄씩 보여 준다. 앞 숫자 `0`은 성공, `1`은 실패이고 뒤에 실패 이유가 붙는다.

| 컨테이너 | 흔한 원인 | 해결 |
|---|---|---|
| sensor-worker | 대기 줄(elasticmq)이 꺼졌거나 비어서 90초 넘게 못 읽음 | `docker start elasticmq` → `docker exec tools python local/init_aws.py` |
| dashboard-api | 프로그램이 죽음 | `docker logs --tail 20 dashboard-api`의 마지막 줄을 보고 [P5](#p5-화면에-api-연결-실패--응답-500) |
| web | 미리보기 서버가 죽음 | `docker logs web`의 마지막 줄 |

### P13. docker push가 denied / unauthorized

| 메시지 | 원인 | 해결 |
|---|---|---|
| `unauthorized: authentication required` / `requested access to the resource is denied` | Docker Hub(또는 ghcr.io)에 로그인 안 함, 또는 계정 이름이 다름 | Docker Hub: 7.4 ② / ghcr.io: 7.5 ③ |
| `insufficient scopes` / `denied: permission_denied` | 토큰에 올리기(Write) 권한이 없음 | Docker Hub: 7.4 ①에서 Read & Write 토큰을 새로 만들어 ② 다시 / ghcr.io: 7.5 ② → ③ |
| `connect: connection refused` (`localhost:5001`) | 연습용 레지스트리가 꺼짐 | 7.2 첫 상자 (`docker run -d --name registry …`), 이미 있다고 나오면 `docker start registry` |
| `fatal: not a git repository` | 레포 폴더 밖에서 실행 (태그에 넣을 커밋 번호를 못 읽음) | 상자 첫 줄 `cd ~/iot-cloud/iot-app`부터 |

---

## 10. 용어 풀이

| 용어 | 쉬운 말 |
|---|---|
| Docker | 프로그램을 상자(이미지)에 담아 어디서나 똑같이 돌리게 해 주는 도구 |
| Docker 엔진 | 뒤에서 컨테이너를 실제로 돌리는 프로그램. `sudo service docker start`로 켠다 |
| 이미지 | 프로그램 + 실행에 필요한 모든 것을 담은 상자. 바뀌지 않는다 (붕어빵 틀) |
| 컨테이너 | 이미지를 꺼내서 돌리는 것 (붕어빵). 여러 개 만들 수 있다 |
| Dockerfile | 이미지에 무엇을 담을지 적은 레시피 |
| 공개 이미지 | 남이 만들어 Docker Hub에 올려 둔 이미지 (`eclipse-mosquitto`, `amazon/dynamodb-local` 등) |
| 꼬리표 (tag) | 이미지 이름 뒤 `:` 다음 부분 (`:step2`, `:2.0.20`). 어느 버전인지 표시 |
| `docker build` | Dockerfile로 이미지 만들기 |
| `docker run` | 이미지로 컨테이너 만들어 켜기 |
| `docker ps` | 켜진 컨테이너 목록 (`-a`: 꺼진 것까지) |
| `docker logs` | 컨테이너가 찍은 로그 보기 |
| `docker exec` | 켜져 있는 컨테이너 안에서 명령 하나 실행 |
| `docker stop` / `start` / `restart` | 끄기 / 다시 켜기 / 껐다 켜기 (지우지 않음) |
| `docker rm -f` | 강제로 끄고 지우기 |
| 네트워크 (`iot-net`) | 컨테이너끼리 이름으로 서로 찾게 해 주는 울타리 |
| 포트 연결 (`-p 8080:80`) | 내 컴퓨터의 8080번을 컨테이너의 80번으로 이어 줌 |
| `--env-file` | 설정 값(환경 변수)을 파일에서 한꺼번에 넣기 |
| ElasticMQ | SQS와 똑같이 동작하는 대기 줄 프로그램 |
| DynamoDB Local | AWS가 만든 연습용 DynamoDB |
| Vite 미리보기 (`vite preview`) | 빌드한 화면 파일을 보여 주는 Node 서버. step2에서 web이 쓴다 (step2.3에서 nginx로 바꿈) |
| UTC | 세계 표준시. 컨테이너 로그의 시각이 이걸로 찍힌다 (한국 = UTC + 9시간) |
| `.dockerignore` | 이미지 재료에서 뺄 파일 목록 |
| 멀티 스테이지 | Dockerfile에 `FROM`이 여러 개. 앞 단계에서 만든 결과만 마지막 이미지에 담는 방법 (step2.3) |
| HEALTHCHECK | Docker가 주기적으로 컨테이너 상태를 검사하게 하는 Dockerfile 명령. `docker ps`에 `(healthy)` |
| 레지스트리 | 이미지를 올려 두는 창고 (Docker Hub, GitHub ghcr.io, AWS ECR) |
| push / pull | 레지스트리에 올리기 / 받아 오기 |
| 플랫폼 (`linux/amd64`) | 이미지가 도는 OS/CPU 종류. amd64 = 일반 PC · 서버 · EKS 노드의 x86_64 |
| buildx | 플랫폼을 골라 빌드하고 바로 올릴 수 있는 Docker 빌드 명령 |

나머지 용어(큐, 브리지, worker 등)는 [step1 안내서 7장](step1-runbook.md#7-용어-풀이).

---

## 11. 한눈에 보기 (부록)

### 11.1 컨테이너 10개

| 이름 | 이미지 | 내 컴퓨터에서 접속 | 역할 (= 실제 AWS) |
|---|---|---|---|
| mosquitto | `eclipse-mosquitto:2.0.20` | 1883 | 센서 값 접수 (= IoT Core) |
| dynamodb | `amazon/dynamodb-local:2.5.4` | - | 장부 (= DynamoDB) |
| elasticmq | `softwaremill/elasticmq-native:1.6.11` | - | 대기 줄 (= SQS) |
| moto | `motoserver/moto:5.1.4` | - | 알림 통로 · 알림함 (= SNS) |
| tools | `iot-local:step2` | - | 확인 도구 (`docker exec tools ...`) |
| bridge | `iot-local:step2` | - | 시각 붙여 대기 줄로 (= IoT Rule) |
| sensor-worker | `iot-sensor-worker:step2` | 8081 | 확인 · 기록 · 알림 |
| dashboard-api | `iot-dashboard-api:step2` | 8000 | 장부 읽어 화면에 |
| web | `iot-web:step2` | **8080** | 화면 (Vite 미리보기 서버) |
| simulator | `iot-simulator:step2` | - | 가짜 센서 6개 (T2) |

### 11.2 파일

| 파일 | 내용 |
|---|---|
| `local/Dockerfile` | 브리지 + 확인 도구 이미지 |
| `services/sensor-worker/Dockerfile` | worker 이미지 |
| `services/dashboard-api/Dockerfile` | API 이미지 |
| `simulator/Dockerfile` | 시뮬레이터 이미지 |
| `services/web/Dockerfile` | 화면 이미지 (node 하나로 빌드하고 Vite 미리보기로 서빙. `nginx.conf`는 step2.3에서 사용) |
| `.dockerignore` | 이미지에 넣지 않을 것 (step2: 비밀 정보 · `.git` · `.venv` · `node_modules`만) |
| `docker/env.docker` | 컨테이너 공통 설정 (접속 주소는 컨테이너 이름) |
| `docker/build.sh` · `up.sh` · `down.sh` · `test.sh` · `push.sh` | 이미지 5개 만들기 · 9개 띄우기(`IMAGE_PREFIX`로 레지스트리 이미지) · 모두 지우기 · 테스트 · 레지스트리에 올리기(linux/amd64) |

### 11.3 자주 쓰는 명령 (T1)

| 명령 | 하는 일 |
|---|---|
| `docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'` | 켜진 컨테이너 |
| `docker logs --tail 20 이름` | 로그 마지막 20줄 |
| `docker exec tools python local/show.py state` | 센서별 상태 |
| `docker exec tools python local/show.py alerts` | 알림 (꺼내면서 지움) |
| `docker exec tools python local/show.py anomalies` | 오늘 이상징후 |
| `docker exec tools python local/check_sensors.py` | 센서별 연결 상태 |
| `docker exec tools python local/sqs_tool.py stats` | 대기 줄 · DLQ 건수 |
| `docker exec tools python local/init_aws.py` | 대기 줄 · 장부 다시 만들기 |
| `docker exec bridge cat out/iot-rule-errors.jsonl` | 브리지가 걸러 낸 메시지 |
| `bash docker/push.sh goungbast251` | 이미지 5개를 linux/amd64로 Docker Hub에 올리기 (태그 step2 · step2-커밋) |
| `docker buildx imagetools inspect 이미지` | 레지스트리에 올라간 이미지의 플랫폼 확인 |
| `curl -s localhost:8081/metrics \| grep _total` | worker 숫자 |

시뮬레이터 명령(T2)은 step1과 같다: [step1 안내서 8.3](step1-runbook.md#83-시뮬레이터-명령-t6).

### 11.4 주소

| 주소 | 무엇 |
|---|---|
| http://localhost:8080 | 대시보드 화면 |
| http://localhost:8080/api/docs | API 설명서 |
| http://localhost:8081/metrics | worker 숫자 |
