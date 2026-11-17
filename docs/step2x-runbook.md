# step2.x 따라 하기: step2 이미지를 하나씩 개선하기

step2에서 만든 "가장 기본 형태" 이미지를 네 번에 나눠 고친다. **하는 일과 화면은 step2와 똑같고, 이미지를 만드는 방법만 바뀐다.**

| 단계 | 고치는 것 | 이 문서 | 상태 |
|---|---|---|---|
| step2.1 | root가 아닌 사용자로 실행 | [1장](#1-step21-root가-아닌-사용자로-실행) | 완료 (11/16) |
| step2.2 | 이미지 빌드 속도 (명령 순서 · 빌드 캐시) | [2장](#2-step22-이미지-빌드-속도-최적화) | 완료 (11/16) |
| step2.3 | 이미지 크기 (멀티 스테이지 · 바탕 이미지 · 빌드 재료 빼기) | [step2.3 안내서](step2.3-runbook.md) (3장 참고) | 완료 (11/17) |
| step2.4 | Compose로 앱 · DB 함께 실행 | [step2.4 안내서](step2.4-runbook.md) (4장 참고) | 완료 (11/17) |

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. 고쳐 쓸 곳은 없다.
- 상자마다 **"이렇게 보이면 성공"** 그림이 있다. 내 화면과 같으면 다음으로 넘어간다.
- 다르면 그 자리에서 멈추고 그 장의 **문제 해결**에서 같은 증상을 찾는다.

> 그림 속 화면은 2026-11-16에 이 문서의 명령을 그대로 실행해 찍은 **실제 화면**이다.
> 컨테이너 ID, 시각, 크기는 내 화면과 다를 수 있다. **모양과 굵은 글자**가 같으면 성공이다.
> 노란 글자(`← ...`)와 노란 테두리는 설명을 위해 덧붙인 것이다.
> [step2 안내서](step2-runbook.md)를 끝까지 해 봤다고 생각하고 쓴 문서다. 터미널 2개(T1 · T2), 레포 위치 `~/iot-cloud/iot-app`도 step2와 같다.

결과 자료(적용 전 · 후 표, 측정값)는 [step2.x 결과 보고서](step2x-report.md)에 있다.

---

## 목차

- [0. 시작 전에](#0-시작-전에)
- [1. step2.1 root가 아닌 사용자로 실행](#1-step21-root가-아닌-사용자로-실행)
  - [1.1 왜 하나](#11-왜-하나)
  - [1.2 무엇이 바뀌었나](#12-무엇이-바뀌었나)
  - [1.3 코드 받기](#13-코드-받기)
  - [1.4 (비교용) 적용 전 확인](#14-비교용-적용-전-확인)
  - [1.5 이미지 만들기](#15-이미지-만들기)
  - [1.6 띄우기](#16-띄우기)
  - [1.7 실행 사용자 확인](#17-실행-사용자-확인)
  - [1.8 root가 아니면 무엇이 막히나](#18-root가-아니면-무엇이-막히나)
  - [1.9 화면 확인](#19-화면-확인)
  - [1.10 자동 검증 (시나리오 16개)](#110-자동-검증-시나리오-16개)
  - [1.11 끄기](#111-끄기)
  - [1.12 문제 해결](#112-문제-해결)
- [2. step2.2 이미지 빌드 속도 최적화](#2-step22-이미지-빌드-속도-최적화)
  - [2.1 왜 하나](#21-왜-하나)
  - [2.2 무엇이 바뀌었나](#22-무엇이-바뀌었나)
  - [2.3 코드 받기](#23-코드-받기)
  - [2.4 개선 전 빌드 시간 재기](#24-개선-전-빌드-시간-재기)
  - [2.5 개선 후 빌드 시간 재기](#25-개선-후-빌드-시간-재기)
  - [2.6 소스만 바꿨을 때 다시 쓴 단계 보기](#26-소스만-바꿨을-때-다시-쓴-단계-보기)
  - [2.7 부품 목록이 바뀌었을 때 내려받기를 건너뛰는지 보기](#27-부품-목록이-바뀌었을-때-내려받기를-건너뛰는지-보기)
  - [2.8 이미지 만들기](#28-이미지-만들기)
  - [2.9 띄우기 · 확인](#29-띄우기--확인)
  - [2.10 자동 검증 (시나리오 16개)](#210-자동-검증-시나리오-16개)
  - [2.11 끄기 · 정리](#211-끄기--정리)
  - [2.12 문제 해결](#212-문제-해결)

---

## 0. 시작 전에

### 0.1 이미지 태그 규칙

단계마다 이미지에 **단계 이름 태그**를 붙이고, 앞 단계 이미지는 **지우지 않는다** (개선 전 · 후 비교용).

| 태그 | 만드는 단계 | 비고 |
|---|---|---|
| `iot-*:step2` | step2 | 기준선. root로 실행, web 컨테이너 포트 80 |
| `iot-*:step2.1` | step2.1 | 이 문서 1장 |
| `iot-*:step2.2` | step2.2 | 이 문서 2장 |
| `iot-*:measure-<이름>` | step2.2 측정 | `docker/measure.sh`가 만듦. 측정이 끝나면 지워도 됨 |

스크립트는 기본으로 **지금 단계 태그**를 쓴다. 다른 태그로 하려면 변수를 붙인다.

| 스크립트 | 기본 | 다른 태그로 |
|---|---|---|
| `docker/build.sh` | `:step2.2`로 만듦 | `TAG=이름 bash docker/build.sh` |
| `docker/up.sh` | `:step2.2`로 띄움 | `IMAGE_TAG=step2.1 bash docker/up.sh` (앞 단계와 비교할 때) |
| `docker/push.sh` | 태그 `step2.2` · `step2.2-<커밋>`으로 올림 | `STAGE=이름 bash docker/push.sh` |

### 0.2 step2가 켜져 있으면 먼저 끈다

```bash
cd ~/iot-cloud/iot-app
bash docker/down.sh
```

`모두 지움`이 나오면 성공 (이미지는 지워지지 않는다).

---

## 1. step2.1 root가 아닌 사용자로 실행

> **11/17 변경:** step2.1은 서비스 이미지 3개(sensor-worker · dashboard-api · web)만 적용하는 것으로 바꿨다. 지금 기준 안내서는 [step2.1 안내서](step2.1-runbook.md)다. 이 장은 11/16에 5개 모두 적용했던 기록으로 남긴다.

> **step2.2 이후에 1장을 다시 따라 할 때:** main의 스크립트 기본 태그가 `step2.2`로 바뀌었다. 1장은 step2.1 커밋에서 한다: `git switch --detach 93506dc` (그 커밋의 스크립트는 기본 태그가 `step2.1`), 끝나면 `git switch main`. 1.3의 `git switch main` · `git pull` 대신 이 명령을 쓴다.

### 1.1 왜 하나

컨테이너 안의 프로그램은 따로 정하지 않으면 **root(관리자, UID 0)** 로 돈다. step2 이미지 5개가 모두 그랬다.

| | root로 실행 (step2) | 일반 사용자로 실행 (step2.1) |
|---|---|---|
| 프로그램이 뚫리면 | 컨테이너 안 모든 파일을 고치고, 부품을 바꿔 끼울 수 있다 | 자기에게 허락된 폴더 하나에만 쓸 수 있다 |
| Kubernetes (step3 · 4) | `runAsNonRoot: true` 정책이 있으면 **실행 거부** | 통과 |
| 1024 아래 포트(80 등) | 열 수 있다 | 열 수 없다 → 8080 사용 |

비유: 가게 직원에게 **마스터키**(root) 대신 **자기 사물함 열쇠**(일반 사용자)만 준다. 직원이 열쇠를 잃어버려도 가게 전체가 열리지는 않는다.

### 1.2 무엇이 바뀌었나

**Python 이미지 4개** (`iot-local`, `iot-sensor-worker`, `iot-dashboard-api`, `iot-simulator`): Dockerfile 끝부분에 세 줄이 늘었다.

```dockerfile
# 전용 사용자 app(UID 10001)을 만든다
RUN useradd --uid 10001 --user-group --create-home --shell /usr/sbin/nologin app
# (iot-local · iot-simulator만) 실행 중에 써야 하는 폴더 하나만 app 사용자 것으로
RUN mkdir -p /app/out && chown 10001:10001 /app/out
# 이 줄 아래와 컨테이너 실행은 모두 UID 10001로
USER 10001
```

**web 이미지** (`iot-web`): node 이미지에 처음부터 있는 사용자 `node`(UID 1000)를 쓴다.

```dockerfile
EXPOSE 8080                                   # 80 → 8080 (비루트는 80을 못 연다)
HEALTHCHECK ... fetch('http://localhost:8080/')   # 상태 확인 주소도 8080
RUN mkdir -p /app/node_modules/.vite-temp && chown 1000:1000 /app/node_modules/.vite-temp
USER 1000
CMD ["npx", "vite", "preview", "--host", "0.0.0.0", "--port", "8080", "--strictPort"]
```

| 결정 | 이유 |
|---|---|
| `USER 10001`처럼 **숫자**로 적는다 | Kubernetes는 이미지 안의 사용자 목록을 읽지 않는다. 이름(`app`)으로 적으면 root인지 아닌지 판단하지 못해 `runAsNonRoot`에서 거부한다 |
| UID 10001 | 바탕 이미지에 이미 있는 사용자(0 ~ 999, node의 1000)와 겹치지 않게 큰 수 |
| 앱 파일은 **root 소유 그대로** | `COPY` · `pip install`은 root로 했으므로 앱 사용자는 읽고 실행만, 고치지는 못한다 |
| **쓸 폴더 하나만** 앱 사용자 것으로 | 브리지는 `/app/out/iot-rule-errors.jsonl`에, Vite 미리보기는 시작할 때 `node_modules/.vite-temp`에 쓴다. 이 폴더가 없거나 root 것이면 **Permission denied로 꺼진다** ([P1](#p1-web이-꺼짐-eacces-permission-denied-vite-temp), [P2](#p2-bridge가-꺼짐-permission-denied-out)) |
| 사용자 만들기는 **설치 뒤**에 둔다 | step2.1은 "누구로 실행하나"만 바꾼다. 명령 순서 · 캐시는 step2.2에서 |
| 공개 이미지 4개(mosquitto 등)는 고치지 않는다 | 남이 만든 이미지다. 어떤 사용자로 도는지만 기록한다 ([1.7](#17-실행-사용자-확인)) |

스크립트 변경: `build.sh` · `up.sh` · `push.sh` 기본 태그 `step2.1`, `up.sh`의 web 연결 `-p 8080:8080`, 확인용 `docker/check-users.sh` 추가.

### 1.3 코드 받기

**T1**에서:

```bash
cd ~/iot-cloud/iot-app
git switch main
git pull
grep -c "USER 10001" local/Dockerfile simulator/Dockerfile services/*/Dockerfile
```

**이렇게 보이면 성공** (web은 `USER 1000`이라 0):

```
local/Dockerfile:1
simulator/Dockerfile:1
services/dashboard-api/Dockerfile:1
services/sensor-worker/Dockerfile:1
services/web/Dockerfile:0
```

### 1.4 (비교용) 적용 전 확인

step2 이미지(`:step2`)가 내 컴퓨터에 남아 있으면, 먼저 step2 이미지로 띄워서 **누구로 도는지** 본다. 없으면 [1.5](#15-이미지-만들기)로 건너뛴다 (그림만 봐도 된다).

```bash
docker images | grep ':step2 ' | wc -l
```

`5`가 나오면 이어서:

```bash
IMAGE_TAG=step2 bash docker/up.sh
bash docker/check-users.sh
```

**이렇게 보이면 성공**:

![적용 전: 우리 이미지 5개가 root(0)](images/runbook2x/u-before.png)

| 열 | 뜻 |
|---|---|
| 설정 사용자 | 이미지에 적힌 `USER`. 비어 있으면 root |
| exec 사용자 | `docker exec`로 들어갔을 때의 사용자 |
| 1번 프로세스 UID | 컨테이너의 주 프로그램이 **실제로** 도는 사용자 번호 |

확인했으면 끈다:

```bash
bash docker/down.sh
```

### 1.5 이미지 만들기

```bash
bash docker/build.sh
```

처음이면 5 ~ 10분 걸린다. **이렇게 보이면 성공** (맨 끝 다섯 줄):

![step2.1 이미지 5개](images/runbook2x/u-build.png)

크기는 step2와 거의 같다 (사용자 만들기 층이 약 70KB 늘 뿐). 크기 줄이기는 step2.3에서 한다.

### 1.6 띄우기

```bash
bash docker/up.sh
sleep 40
docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
```

**이렇게 보이면 성공**: web · dashboard-api · sensor-worker가 `(healthy)`, web 포트가 **`8080->8080`**.

![step2.1 컨테이너 9개](images/runbook2x/u-ps.png)

`(health: starting)`이면 10초 뒤 마지막 줄만 다시 실행한다. `(unhealthy)`이거나 web이 목록에 없으면 [P1](#p1-web이-꺼짐-eacces-permission-denied-vite-temp).

### 1.7 실행 사용자 확인

```bash
bash docker/check-users.sh
```

**이렇게 보이면 성공**: 우리 이미지(`:step2.1`) 줄에 `root(0)`가 없다. Python은 `app(10001)`, web은 `node(1000)`.

![적용 후: 우리 이미지 5개가 10001 / 1000](images/runbook2x/u-users.png)

공개 이미지 4개는 고치지 않았으므로 그대로다:

| 컨테이너 | 결과 | 설명 |
|---|---|---|
| mosquitto | exec는 root, 1번 프로세스는 **1883** | root로 시작한 뒤 스스로 `mosquitto` 사용자로 바꾼다 |
| dynamodb | 1000 | 이미지에 `USER dynamodblocal` |
| elasticmq | 1001 | 이미지에 `USER 1001:0` |
| moto | **root(0)** | 이미지가 root로 실행. 로컬 연습용 대체물이고 실제 AWS(step3 이후)에서는 쓰지 않는다 |

### 1.8 root가 아니면 무엇이 막히나

```bash
docker exec bridge touch /app/test.txt
docker exec web touch /app/test.txt
docker exec bridge ls -l /app/out
```

**이렇게 보이면 성공**: `/app`에 파일을 만들려 하면 `Permission denied`. 브리지 기록 파일은 `/app/out` 안에 `app` 사용자 것으로 있다 (1.10을 마친 뒤에 보면 파일이 있고, 그 전이면 `total 0`).

![/app 쓰기가 막힘](images/runbook2x/u-deny.png)

### 1.9 화면 확인

**T2**에서 시뮬레이터를 띄운다 (step2와 태그만 다르다):

```bash
cd ~/iot-cloud/iot-app
docker run -it --rm --name simulator --network iot-net --env-file docker/env.docker iot-simulator:step2.1
```

30초쯤 뒤 **Windows의 Chrome이나 Edge**에서 연다 (주소는 step2와 같다):

```
http://localhost:8080
```

**이렇게 보이면 성공**: "센서 6개 모두 정상입니다", 그래프 6개가 움직인다.

![step2.1 대시보드](images/runbook2x/u-web.png)

확인했으면 **T2**에서 `quit` 입력 후 Enter로 시뮬레이터를 끈다.

### 1.10 자동 검증 (시나리오 16개)

시뮬레이터가 꺼진 상태에서 **T1**:

```bash
docker run --rm --name verify --network iot-net --env-file docker/env.docker iot-simulator:step2.1 python -m sim.verify
```

3분쯤 걸린다. **이렇게 보이면 성공**: 마지막 줄 `결과: 16개 중 16개 통과`.

![자동 검증 16/16](images/runbook2x/u-verify.png)

검증을 돌리면 TC-04(잘못된 메시지)가 브리지 기록 파일을 만든다. 이제 [1.8](#18-root가-아니면-무엇이-막히나)의 세 번째 명령을 다시 하면 `iot-rule-errors.jsonl`이 `app app` 소유로 보인다.

자동 테스트(71개)도 step2와 같은 방법으로 돌릴 수 있다 (코드는 바뀌지 않았으므로 결과도 같다):

```bash
docker run --rm -v "$PWD":/src:ro -w /src python:3.12 bash docker/test.sh
```

### 1.11 끄기

```bash
bash docker/down.sh
```

### 1.12 문제 해결

#### P1. web이 꺼짐: `EACCES: permission denied ... .vite-temp`

```bash
docker logs web 2>&1 | grep -i eacces
```

`/app/node_modules/.vite-temp/...`가 보이면, Vite 미리보기가 시작할 때 설정 파일을 변환해 쓰는 폴더를 node 사용자가 못 쓰는 것이다. Dockerfile에 아래 줄이 `USER 1000` **위에** 있는지 확인하고 다시 만든다.

```bash
grep -n "vite-temp\|USER" services/web/Dockerfile
```

```
RUN mkdir -p /app/node_modules/.vite-temp && chown 1000:1000 /app/node_modules/.vite-temp
USER 1000
```

없으면 `git pull` 후 `bash docker/build.sh` → `bash docker/down.sh` → `bash docker/up.sh`.

#### P2. bridge가 꺼짐: `Permission denied: 'out'`

```bash
docker logs bridge 2>&1 | tail -5
```

`PermissionError`와 `out`이 보이면 `/app/out` 폴더 주인이 app 사용자가 아니다. `local/Dockerfile`에 `chown 10001:10001 /app/out` 줄이 있는지 확인하고 P1과 같이 다시 만든다.

#### P3. 화면이 안 열림 (사이트에 연결할 수 없음)

web 포트가 `8080->80`으로 되어 있으면 옛 방식으로 띄운 것이다. step2.1 web은 컨테이너 안에서 8080을 연다.

```bash
docker ps --format '{{.Names}} {{.Ports}}' | grep web
```

`0.0.0.0:8080->8080/tcp`가 아니면 `bash docker/down.sh` → `bash docker/up.sh`. 직접 띄울 때는 `-p 8080:8080`.

#### P4. `Conflict. The container name "/mosquitto" is already in use`

step2(또는 1.4 비교용)가 아직 켜져 있다. `bash docker/down.sh` 후 다시 `bash docker/up.sh`.

#### P5. `check-users.sh`에 우리 이미지가 `:step2`로 나옴

1.4에서 띄운 step2 이미지가 남아 있다. `bash docker/down.sh` → `bash docker/up.sh` (변수 없이) 후 다시 확인.

---

## 2. step2.2 이미지 빌드 속도 최적화

> **11/17 변경:** step2.2도 서비스 이미지 3개(sensor-worker · dashboard-api · web)만 대상으로 다시 정리했다. 지금 기준 안내서는 [step2.2 안내서](step2.2-runbook.md)다. 이 장은 11/16에 5개 모두 적용했던 기록으로 남긴다.

### 2.1 왜 하나

Docker는 Dockerfile을 **위에서부터 한 줄씩** 실행하고, 줄마다 결과를 저장해 둔다 (빌드 캐시). 다음 빌드 때 어떤 줄의 재료(명령 · 복사할 파일 내용)가 지난번과 같으면 실행하지 않고 저장해 둔 결과를 쓴다. 빌드 기록에 **`CACHED`** 라고 나온다.

규칙은 하나다: **어떤 줄이 바뀌면, 그 줄과 그 아래는 모두 다시 실행한다.**

step2.1까지는 `소스 전체 복사` → `부품 설치` 순서였다. 그래서 코드 한 줄만 고쳐도 복사가 바뀌고, 그 아래 **부품 설치(가장 오래 걸리는 줄)를 처음부터 다시** 했다.

![명령 순서에 따라 다시 실행되는 줄](images/runbook2x/s-layers.png)

비유: 가방을 쌀 때 **매일 바뀌는 도시락을 맨 아래**에 넣으면, 도시락을 바꿀 때마다 가방을 다 꺼내야 한다. 잘 안 바뀌는 것(책)을 아래, 매일 바뀌는 것(도시락)을 위에 넣으면 위만 바꾸면 된다.

| 방법 | 하는 것 | 빨라지는 경우 |
|---|---|---|
| ① 명령 순서 | 부품 목록 파일만 먼저 복사 → 설치 → 소스 복사 | **소스만 고쳤을 때**: 설치 줄이 `CACHED` |
| ② 빌드 캐시 마운트 | 설치 줄에 `--mount=type=cache`를 붙여, 내려받은 부품 파일을 이미지 밖 보관함에 두고 다음 빌드에서 다시 씀 | **부품 목록이 바뀌었을 때**: 설치는 다시 하지만 이미 받은 부품은 **내려받지 않음** |

### 2.2 무엇이 바뀌었나

**Python 이미지 4개** (예: `services/dashboard-api/Dockerfile`, 주석 빼고 순서만):

```dockerfile
# step2.1 (개선 전)                          # step2.2 (개선 후)
FROM python:3.12                             FROM python:3.12
WORKDIR /app                                 WORKDIR /app
COPY services/dashboard-api/ /app/           RUN useradd --uid 10001 ... app          # ← 위로
RUN pip install -r requirements.txt          COPY services/dashboard-api/requirements.txt /app/requirements.txt
RUN useradd --uid 10001 ... app              RUN --mount=type=cache,target=/root/.cache/pip \
USER 10001                                       pip install -r requirements.txt       # ← ② 캐시 마운트
                                             COPY services/dashboard-api/ /app/       # ← 소스는 맨 아래
                                             USER 10001
```

**web 이미지**:

```dockerfile
# step2.1 (개선 전)                          # step2.2 (개선 후)
COPY services/web/ /app/                     COPY services/web/package.json services/web/package-lock.json /app/
RUN npm ci && npm run build                  RUN --mount=type=cache,target=/root/.npm \
RUN mkdir -p .../.vite-temp && chown ...         npm ci
USER 1000                                    RUN mkdir -p .../.vite-temp && chown ...  # ← npm ci 바로 뒤
                                             COPY services/web/ /app/
                                             RUN npm run build
                                             USER 1000
```

| 결정 | 이유 |
|---|---|
| 사용자 만들기(`useradd`) · `/app/out` 만들기를 **맨 위**로 | 바뀔 일이 없는 줄이다. 소스 복사 아래에 있으면 코드를 고칠 때마다 다시 실행된다 |
| `iot-local`의 설치 목록을 **파일로 뺌** (`local/requirements-bridge.txt`) | step2.1까지는 Dockerfile 안에 `pip install "boto3..." "paho-mqtt..."`로 적혀 있었다. 목록 파일이 있어야 "목록만 먼저 복사"를 할 수 있다. 내용은 같다 (moto 제외) |
| web의 `.vite-temp` 줄을 **`npm ci` 바로 뒤**로 | `node_modules` 폴더가 생긴 다음이어야 하고, 소스 복사보다 위에 있어야 소스를 고쳐도 다시 실행되지 않는다 |
| 캐시 마운트 줄은 **`USER` 줄 위** | 설치는 root로 한다. 그래서 캐시 위치가 root의 집 폴더(`/root/.cache/pip`, `/root/.npm`)다 |
| 소스 복사는 그대로 **폴더 전체** | 목록 파일이 한 번 더 복사되지만 내용이 같아 문제없다. 무엇을 뺄지는 step2.3(`.dockerignore`)에서 |

스크립트 변경: `build.sh` · `up.sh` · `push.sh` 기본 태그 `step2.2`, 측정용 `docker/measure.sh` 추가.

### 2.3 코드 받기

**T1**에서:

```bash
cd ~/iot-cloud/iot-app
git switch main
git pull
grep -c "mount=type=cache" local/Dockerfile simulator/Dockerfile services/*/Dockerfile
```

**이렇게 보이면 성공** (5개 모두 `1`):

```
local/Dockerfile:1
simulator/Dockerfile:1
services/dashboard-api/Dockerfile:1
services/sensor-worker/Dockerfile:1
services/web/Dockerfile:1
```

### 2.4 개선 전 빌드 시간 재기

같은 컴퓨터에서 **개선 전(step2.1)** 과 **개선 후(step2.2)** 를 재야 비교가 된다. 먼저 step2.1 코드를 옆 폴더에 꺼낸다 (main은 그대로 둔다):

```bash
git worktree add ../iot-app-step2.1 93506dc
```

`Preparing worktree (detached HEAD 93506dc)`가 나오면 성공. 이제 그 폴더의 Dockerfile로 잰다:

```bash
bash docker/measure.sh ../iot-app-step2.1 before
```

이미지 5개 × 4번 빌드한다. **10 ~ 20분** 걸린다 (인터넷 속도에 따라 다름). 측정 스크립트가 하는 일:

| 경우 | 하는 것 | 실제로 일어나는 일 |
|---|---|---|
| (a) 처음 | 빌드 캐시를 모두 지우고 빌드 | 처음 빌드하는 상황 (바탕 이미지 `python:3.12` · `node:22`는 이미 받아 둔 것을 씀) |
| (b) 변경 없음 | 그대로 다시 빌드 | 모든 줄 `CACHED` |
| (c) 소스 한 줄 | 소스 파일 끝에 주석 한 줄을 붙이고 빌드 | **코드를 고친 상황** |
| (d) 부품 목록 | `requirements.txt`(web은 `package.json`의 version 값)를 바꾸고 빌드 | **부품을 추가 · 변경한 상황** |

(c) · (d)에서 바꾼 파일은 빌드가 끝나면 **자동으로 원래대로** 돌려놓는다 (중간에 Ctrl+C로 멈춰도).

**이렇게 보이면 성공** (숫자는 컴퓨터마다 다르다):

![개선 전 측정 결과](images/runbook2x/s-measure-before.png)

**(c) 소스 한 줄**이 (a) 처음의 절반 이상 걸린다. 코드 한 줄을 고쳤는데 부품 설치를 다시 했기 때문이다. `(c) CACHED 단계` 열의 `1/4`는 "FROM을 뺀 4줄 중 1줄(`WORKDIR`)만 다시 썼다"는 뜻이다.

### 2.5 개선 후 빌드 시간 재기

변수 없이 실행하면 지금 폴더(main, step2.2)를 잰다:

```bash
bash docker/measure.sh
```

**이렇게 보이면 성공**: (c) 소스 한 줄이 **1초 안팎**, (d) 부품 목록이 2.4보다 짧다.

![개선 후 측정 결과](images/runbook2x/s-measure-after.png)

결과 파일은 `out/measure/before/times.tsv`, `out/measure/now/times.tsv`에 남는다 (`out/`은 git에 올라가지 않는다). (c) · (d)만 나란히 보려면:

```bash
paste out/measure/before/times.tsv out/measure/now/times.tsv | cut -f1,4,5,11,12
```

왼쪽 두 숫자가 개선 전, 오른쪽 두 숫자가 개선 후다.

### 2.6 소스만 바꿨을 때 다시 쓴 단계 보기

측정 때 남긴 빌드 기록에서 (c)의 줄별 결과만 뽑는다. 먼저 **개선 전**:

```bash
grep -E '^#[0-9]+ (\[|CACHED)' out/measure/before/logs/iot-dashboard-api-c.log | grep -v internal
```

![개선 전: pip install을 다시 함](images/runbook2x/s-cached-before.png)

> 줄 순서는 `[2/5]`처럼 대괄호 안 숫자로 본다. Docker가 여러 줄을 한꺼번에 확인하기 때문에 기록 순서가 섞여 나올 때가 있다.

`CACHED`가 `WORKDIR` 하나뿐이다. `COPY`가 바뀌었으므로 그 아래 `pip install` · `useradd`를 모두 다시 했다.

**개선 후**:

```bash
grep -E '^#[0-9]+ (\[|CACHED)' out/measure/now/logs/iot-dashboard-api-c.log | grep -v internal
```

![개선 후: 마지막 COPY만 다시 함](images/runbook2x/s-cached-after.png)

**이렇게 보이면 성공**: `pip install` 줄 아래에 **`CACHED`**. 다시 한 것은 맨 아래 `COPY` 한 줄뿐이다.

> 개선 후 기록은 `[stage-0 4/6]`처럼 앞에 `stage-0`이 붙는다. 캐시 마운트(`--mount`)를 쓰면 BuildKit이 붙이는 이름이고 뜻은 같다.

### 2.7 부품 목록이 바뀌었을 때 내려받기를 건너뛰는지 보기

(d)의 빌드 기록에서 pip가 **내려받은 것**(`Downloading`)과 **보관함에서 꺼낸 것**(`Using cached`)을 센다:

```bash
for v in before now; do
  printf '%-7s 내려받음 %3s  보관함 %3s\n' $v \
    $(grep -c ' Downloading ' out/measure/$v/logs/iot-dashboard-api-d.log) \
    $(grep -c 'Using cached' out/measure/$v/logs/iot-dashboard-api-d.log)
done
```

**이렇게 보이면 성공**: 개선 후(`now`)는 내려받음 `0`.

![부품 파일을 보관함에서 꺼냄](images/runbook2x/s-pipcache.png)

부품 목록이 바뀌면 설치 줄은 다시 실행된다(①만으로는 못 막음). ②가 있으면 **다시 실행해도 인터넷에서 받지 않는다**. 인터넷이 느릴수록 차이가 커진다.

### 2.8 이미지 만들기

측정이 끝났으면 실제로 쓸 `:step2.2` 이미지를 만든다:

```bash
bash docker/build.sh
```

빌드 캐시가 남아 있어 1분 안에 끝난다. **이렇게 보이면 성공** (맨 끝 다섯 줄):

![step2.2 이미지 5개](images/runbook2x/s-build.png)

크기가 step2.1보다 조금 작다 (예: dashboard-api 1.79GB → 1.73GB). 예전에는 pip · npm이 내려받은 파일 보관함(`/root/.cache/pip`, `/root/.npm`)이 이미지 안에 남았는데, 이제는 이미지 **밖**에 두기 때문이다. 본격적인 크기 줄이기는 step2.3에서 한다.

### 2.9 띄우기 · 확인

명령은 step2.1과 같다 (태그만 `:step2.2`).

```bash
bash docker/up.sh
sleep 40
docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
```

**이렇게 보이면 성공**: web · dashboard-api · sensor-worker가 `(healthy)`.

![step2.2 컨테이너 9개](images/runbook2x/s-ps.png)

실행 사용자도 step2.1과 같은지 본다 (순서만 바꿨으므로 그대로여야 한다):

```bash
bash docker/check-users.sh | grep step2.2
```

`app(10001)` 5줄, `node(1000)` 1줄이면 성공.

**T2**에서 시뮬레이터를 띄우고 `http://localhost:8080`을 연다:

```bash
cd ~/iot-cloud/iot-app
docker run -it --rm --name simulator --network iot-net --env-file docker/env.docker iot-simulator:step2.2
```

![step2.2 대시보드](images/runbook2x/s-web.png)

확인했으면 **T2**에서 `quit`.

### 2.10 자동 검증 (시나리오 16개)

시뮬레이터가 꺼진 상태에서 **T1**:

```bash
docker run --rm --name verify --network iot-net --env-file docker/env.docker iot-simulator:step2.2 python -m sim.verify
```

3분쯤 걸린다. **이렇게 보이면 성공**: 마지막 줄 `결과: 16개 중 16개 통과`.

![자동 검증 16/16](images/runbook2x/s-verify.png)

자동 테스트(71개)는 코드가 바뀌지 않았으므로 step2.1과 같다 ([1.10](#110-자동-검증-시나리오-16개) 끝의 명령).

### 2.11 끄기 · 정리

```bash
bash docker/down.sh
git worktree remove ../iot-app-step2.1
```

측정에 쓴 이미지(`iot-*:measure-before`, `iot-*:measure-now`)는 비교가 끝났으면 지워도 된다:

```bash
docker images --format '{{.Repository}}:{{.Tag}}' | grep ':measure-' | xargs -r docker rmi
```

### 2.12 문제 해결

#### P6. `the --mount option requires BuildKit`

BuildKit이 꺼져 있다. Docker Engine 23 이상은 기본으로 켜져 있다.

```bash
docker version --format '{{.Server.Version}}'
```

23보다 낮으면 앞에 `DOCKER_BUILDKIT=1`을 붙여 다시 한다: `DOCKER_BUILDKIT=1 bash docker/build.sh`.

#### P7. (c)에서 `pip install`이 `CACHED`가 아님

1. `git pull`을 안 해서 Dockerfile이 step2.1 그대로일 수 있다 → 2.3의 확인 명령.
2. (c)가 아니라 (d) 기록을 봤을 수 있다 → 파일 이름 끝이 `-c.log`인지 확인.

#### P8. 측정 중에 멈췄는데 파일이 바뀐 채로 남은 것 같다

스크립트는 멈춰도 원래대로 돌려놓는다. 확인:

```bash
git status --short
git -C ../iot-app-step2.1 status --short
```

아무것도 안 나오면 정상. 무언가 나오면 `git restore <파일>`(옆 폴더는 `git -C ../iot-app-step2.1 restore <파일>`).

#### P9. `fatal: '../iot-app-step2.1' already exists`

전에 꺼내 둔 폴더가 있다. 그대로 써도 된다 (2.4의 `measure.sh` 명령으로 바로 넘어감). 새로 꺼내려면 `git worktree remove --force ../iot-app-step2.1` 후 다시.

## 3. step2.3 이미지 크기 최적화

> **11/17:** step2.3은 서비스 이미지 3개 기준으로 따로 정리했다. → [step2.3 안내서](step2.3-runbook.md)

## 4. step2.4 Compose로 APP · DB 함께 실행

> **11/17:** step2.4는 따로 정리했다. → [step2.4 안내서](step2.4-runbook.md) (`compose.yaml` 줄별 설명, `up` · `ps` · `logs` · 자동 검증 16/16 · `down`, step2 방식과 명령 수 비교)
