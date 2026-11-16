# step2.x 따라 하기: step2 이미지를 하나씩 개선하기

step2에서 만든 "가장 기본 형태" 이미지를 네 번에 나눠 고친다. **하는 일과 화면은 step2와 똑같고, 이미지를 만드는 방법만 바뀐다.**

| 단계 | 고치는 것 | 이 문서 | 상태 |
|---|---|---|---|
| step2.1 | root가 아닌 사용자로 실행 | [1장](#1-step21-root가-아닌-사용자로-실행) | 완료 (11/16) |
| step2.2 | 이미지 빌드 속도 (명령 순서 · 빌드 캐시) | 2장 | 다음 |
| step2.3 | 이미지 크기 (멀티 스테이지 · 바탕 이미지 · 빌드 재료 빼기) | 3장 | |
| step2.4 | Compose로 앱 · DB 함께 실행 | 4장 | |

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

---

## 0. 시작 전에

### 0.1 이미지 태그 규칙

단계마다 이미지에 **단계 이름 태그**를 붙이고, 앞 단계 이미지는 **지우지 않는다** (개선 전 · 후 비교용).

| 태그 | 만드는 단계 | 비고 |
|---|---|---|
| `iot-*:step2` | step2 | 기준선. root로 실행, web 컨테이너 포트 80 |
| `iot-*:step2.1` | step2.1 | 이 문서 1장 |

스크립트는 기본으로 **지금 단계 태그**를 쓴다. 다른 태그로 하려면 변수를 붙인다.

| 스크립트 | 기본 | 다른 태그로 |
|---|---|---|
| `docker/build.sh` | `:step2.1`로 만듦 | `TAG=이름 bash docker/build.sh` |
| `docker/up.sh` | `:step2.1`로 띄움 | `IMAGE_TAG=step2 bash docker/up.sh` (step2와 비교할 때) |
| `docker/push.sh` | 태그 `step2.1` · `step2.1-<커밋>`으로 올림 | `STAGE=이름 bash docker/push.sh` |

### 0.2 step2가 켜져 있으면 먼저 끈다

```bash
cd ~/iot-cloud/iot-app
bash docker/down.sh
```

`모두 지움`이 나오면 성공 (이미지는 지워지지 않는다).

---

## 1. step2.1 root가 아닌 사용자로 실행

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

(step2.2에서 채운다)

## 3. step2.3 이미지 크기 최적화

(step2.3에서 채운다)

## 4. step2.4 Compose로 APP · DB 함께 실행

(step2.4에서 채운다)
