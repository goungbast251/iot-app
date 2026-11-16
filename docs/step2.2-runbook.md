# step2.2 따라 하기: 앱 이미지 3개 빌드 속도 개선

step2에서 만든 앱 이미지 3개(sensor-worker · dashboard-api · web)의 Dockerfile을 고쳐 **다시 빌드하는 시간을 줄인다.** 하는 일과 화면은 step2와 똑같고, 이미지를 만드는 방법만 바뀐다.

| 컨테이너 | 개선 전 (로컬 / Docker Hub) | 개선 후 (로컬 / Docker Hub) |
|---|---|---|
| sensor-worker | `iot-sensor-worker:step2` / `goungbast251/iot-sensor-worker:step2` | `iot-sensor-worker:step2.2` / `goungbast251/iot-sensor-worker:step2.2` |
| dashboard-api | `iot-dashboard-api:step2` / `goungbast251/iot-dashboard-api:step2` | `iot-dashboard-api:step2.2` / `goungbast251/iot-dashboard-api:step2.2` |
| web | `iot-web:step2` / `goungbast251/iot-web:step2` | `iot-web:step2.2` / `goungbast251/iot-web:step2.2` |

도구 이미지 2개(`iot-local` 초기화 · 브리지, `iot-simulator` 시뮬레이터)는 고치지 않고 **step2 것을 그대로** 쓴다.

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. 고쳐 쓸 곳은 없다.
- 상자마다 **"이렇게 보이면 성공"** 그림이 있다. 내 화면과 같으면 다음으로 넘어간다.
- 다르면 그 자리에서 멈추고 [14. 문제 해결](#14-문제-해결)에서 같은 증상을 찾는다.

> 그림 속 화면은 2026-11-17에 이 문서의 명령을 그대로 실행해 찍은 **실제 화면**이다.
> 시간(초), 컨테이너 ID, 시각은 내 화면과 다를 수 있다. **모양과 굵은 글자**가 같으면 성공이다.
> 노란 글자(`← ...`)와 노란 테두리는 설명을 위해 덧붙인 것이다.
> [step2 안내서](step2-runbook.md)를 끝까지 해 봤다고 생각하고 쓴 문서다. 터미널 2개(T1 · T2), 레포 위치 `~/iot-cloud/iot-app`도 step2와 같다.

---

## 목차

- [0. 시작 전에](#0-시작-전에)
- [1. 왜 하나](#1-왜-하나)
- [2. 무엇이 바뀌었나](#2-무엇이-바뀌었나)
- [3. 코드 받기](#3-코드-받기)
- [4. 개선 전 빌드 시간 재기](#4-개선-전-빌드-시간-재기)
- [5. 개선 후 빌드 시간 재기](#5-개선-후-빌드-시간-재기)
- [6. 소스만 바꿨을 때 다시 쓴 단계 보기](#6-소스만-바꿨을-때-다시-쓴-단계-보기)
- [7. 부품 목록이 바뀌었을 때 내려받기를 건너뛰는지 보기](#7-부품-목록이-바뀌었을-때-내려받기를-건너뛰는지-보기)
- [8. 이미지 만들기](#8-이미지-만들기)
- [9. 띄우기 · 확인](#9-띄우기--확인)
- [10. 화면 확인](#10-화면-확인)
- [11. 자동 검증 (시나리오 16개)](#11-자동-검증-시나리오-16개)
- [12. Docker Hub에 올리기](#12-docker-hub에-올리기)
- [13. 끄기 · 정리](#13-끄기--정리)
- [14. 문제 해결](#14-문제-해결)
- [15. 결과 요약](#15-결과-요약)

---

## 0. 시작 전에

### 0.1 필요한 것

| 항목 | 확인 명령 | 이렇게 나오면 됨 |
|---|---|---|
| step2 이미지 5개 | `docker images \| grep ':step2 '` | `iot-local` · `iot-sensor-worker` · `iot-dashboard-api` · `iot-simulator` · `iot-web` 5줄 |
| Docker Engine 23 이상 (BuildKit 기본) | `docker version --format '{{.Server.Version}}'` | 23 이상 숫자 |
| Docker Hub 로그인 (12장에서만) | `docker login` | `Login Succeeded` |

step2 이미지가 없으면 [step2 안내서 1장](step2-runbook.md)으로 먼저 만든다.

### 0.2 이번에 쓰는 스크립트 변수

스크립트는 원래 이미지 5개를 모두 다룬다. 이번에는 **3개만** 다루도록 변수를 붙인다.

| 변수 | 쓰는 곳 | 뜻 |
|---|---|---|
| `IMAGES="sensor-worker dashboard-api web"` | `build.sh` · `measure.sh` · `push.sh` | 이 3개 이미지만 (이름에서 `iot-`를 뺀 것) |
| `TOOLS_TAG=step2` | `up.sh` | 도구 이미지 `iot-local`은 `:step2`를 씀 (앱 3개는 `:step2.2`) |

이번에 생기는 태그:

| 태그 | 만드는 곳 | 비고 |
|---|---|---|
| `iot-*:step2` | step2 | 개선 전. **지우지 않는다** (비교용) |
| `iot-*:step2.2` | 8장 | 개선 후 (앱 3개) |
| `iot-*:measure-before`, `iot-*:measure-now` | 4 · 5장 | 측정할 때 생김. 13장에서 지운다 |

---

## 1. 왜 하나

Docker는 Dockerfile을 **위에서부터 한 줄씩** 실행하고, 줄마다 결과를 저장해 둔다 (빌드 캐시). 다음 빌드 때 어떤 줄의 재료(명령 · 복사할 파일 내용)가 지난번과 같으면 실행하지 않고 저장해 둔 결과를 쓴다. 빌드 기록에 **`CACHED`** 라고 나온다.

규칙은 하나다: **어떤 줄이 바뀌면, 그 줄과 그 아래는 모두 다시 실행한다.**

step2의 Dockerfile은 `소스 전체 복사` → `부품 설치` 순서다. 그래서 코드 한 줄만 고쳐도 복사가 바뀌고, 그 아래 **부품 설치(가장 오래 걸리는 줄)를 처음부터 다시** 한다.

![명령 순서에 따라 다시 실행되는 줄](images/step22/t-layers.png)

비유: 가방을 쌀 때 **매일 바뀌는 도시락을 맨 아래**에 넣으면, 도시락을 바꿀 때마다 가방을 다 꺼내야 한다. 잘 안 바뀌는 것(책)을 아래, 매일 바뀌는 것(도시락)을 위에 넣으면 위만 바꾸면 된다.

| 방법 | 하는 것 | 빨라지는 경우 |
|---|---|---|
| ① 명령 순서 | 부품 목록 파일만 먼저 복사 → 설치 → 소스 복사 | **소스만 고쳤을 때**: 설치 줄이 `CACHED` |
| ② 빌드 캐시 마운트 | 설치 줄에 `--mount=type=cache`를 붙여, 내려받은 부품 파일을 이미지 밖 보관함에 두고 다음 빌드에서 다시 씀 | **부품 목록이 바뀌었을 때**: 설치는 다시 하지만 이미 받은 부품은 **내려받지 않음** |

---

## 2. 무엇이 바뀌었나

**sensor-worker · dashboard-api** (dashboard-api 예, 주석 빼고 순서만):

```dockerfile
# step2 (개선 전)                            # step2.2 (개선 후)
FROM python:3.12                             FROM python:3.12
WORKDIR /app                                 WORKDIR /app
COPY services/dashboard-api/ /app/           ENV PYTHONUNBUFFERED=1
RUN pip install -r requirements.txt          RUN useradd --uid 10001 ... app          # 바뀔 일이 없어 위로
ENV PYTHONUNBUFFERED=1                       COPY services/dashboard-api/requirements.txt /app/requirements.txt   # ① 목록만 먼저
...                                          RUN --mount=type=cache,target=/root/.cache/pip \
                                                 pip install -r requirements.txt       # ② 캐시 마운트
                                             COPY services/dashboard-api/ /app/       # ① 소스는 맨 아래
                                             USER 10001
```

sensor-worker는 같은 방식에 `COPY schema/`(소스보다 덜 바뀜)가 설치와 소스 사이에 들어간다.

**web**:

```dockerfile
# step2 (개선 전)                            # step2.2 (개선 후)
FROM node:22                                 FROM node:22
WORKDIR /app                                 WORKDIR /app
COPY services/web/ /app/                     ENV API_URL=http://dashboard-api:8000
RUN npm ci && npm run build                  COPY services/web/package.json services/web/package-lock.json /app/   # ① 목록만 먼저
ENV API_URL=http://dashboard-api:8000        RUN --mount=type=cache,target=/root/.npm \
EXPOSE 80                                        npm ci                                # ② 캐시 마운트
...                                          RUN mkdir -p .../.vite-temp && chown 1000:1000 ...
                                             COPY services/web/ /app/                 # ① 소스
                                             RUN npm run build                        # 화면 만들기는 소스 뒤
                                             USER 1000
                                             (포트 8080)
```

| 결정 | 이유 |
|---|---|
| `npm ci && npm run build` 한 줄을 **두 줄로 나눔** | `npm ci`(설치)는 목록 파일만 있으면 되고, `npm run build`(화면 만들기)는 소스가 있어야 한다. 한 줄이면 소스가 바뀔 때 설치도 다시 한다 |
| 캐시 마운트 줄은 **`USER` 줄 위** | 설치는 root로 한다. 그래서 보관함 위치가 root의 집 폴더(`/root/.cache/pip`, `/root/.npm`)다 |
| 소스 복사는 그대로 **폴더 전체** | 목록 파일이 한 번 더 복사되지만 내용이 같아 문제없다 |

> **함께 들어간 변경 (step2.1, 빌드 속도와는 무관):** 지금 레포의 Dockerfile은 root가 아닌 사용자로 실행하도록 이미 바뀌어 있다 — Python 이미지는 `useradd` + `USER 10001`, web은 `USER 1000`(node)이고 **web 컨테이너 포트가 80 → 8080**. 이 줄들은 빌드 시간에 거의 영향이 없다(`useradd` 1초 미만). 내 컴퓨터에서 여는 주소는 그대로 `http://localhost:8080`이다.

---

## 3. 코드 받기

**T1**에서:

```bash
cd ~/iot-cloud/iot-app
git switch main
git pull
grep -c "mount=type=cache" services/sensor-worker/Dockerfile services/dashboard-api/Dockerfile services/web/Dockerfile
```

**이렇게 보이면 성공** (3개 모두 `1`):

```
services/sensor-worker/Dockerfile:1
services/dashboard-api/Dockerfile:1
services/web/Dockerfile:1
```

---

## 4. 개선 전 빌드 시간 재기

같은 컴퓨터에서 **개선 전(step2)** 과 **개선 후(step2.2)** 를 재야 비교가 된다. 먼저 step2 코드를 옆 폴더에 꺼낸다 (main은 그대로 둔다):

```bash
git worktree add ../iot-app-step2 87293bb
```

`Preparing worktree (detached HEAD 87293bb)`가 나오면 성공. 이제 그 폴더의 Dockerfile로 3개 이미지를 잰다:

```bash
IMAGES="sensor-worker dashboard-api web" bash docker/measure.sh ../iot-app-step2 before
```

이미지 3개 × 4번 빌드한다. **5 ~ 15분** 걸린다 (인터넷 속도에 따라 다름). 측정 스크립트가 하는 일:

| 경우 | 하는 것 | 실제로 일어나는 일 |
|---|---|---|
| (a) 처음 | 빌드 캐시를 모두 지우고 빌드 | 처음 빌드하는 상황 (바탕 이미지 `python:3.12` · `node:22`는 이미 받아 둔 것을 씀) |
| (b) 변경 없음 | 그대로 다시 빌드 | 모든 줄 `CACHED` |
| (c) 소스 한 줄 | 소스 파일 끝에 주석 한 줄을 붙이고 빌드 | **코드를 고친 상황** |
| (d) 부품 목록 | `requirements.txt`(web은 `package.json`의 version 값)를 바꾸고 빌드 | **부품을 추가 · 변경한 상황** |

(c) · (d)에서 바꾼 파일은 빌드가 끝나면 **자동으로 원래대로** 돌려놓는다 (중간에 Ctrl+C로 멈춰도).

> (a) 처음은 `docker builder prune -af`로 **빌드 캐시만** 지운다. 이미지(`:step2` 등)는 지우지 않는다.

**이렇게 보이면 성공** (숫자는 컴퓨터마다 다르다):

![개선 전 측정 결과](images/step22/t-measure-before.png)

**(c) 소스 한 줄**이 (a) 처음의 절반 이상 걸린다. 코드 한 줄을 고쳤는데 부품 설치를 다시 했기 때문이다. `CACHED(c)` 열의 `1/3`은 "FROM을 뺀 3줄 중 1줄(`WORKDIR`)만 다시 썼다"는 뜻이다.

---

## 5. 개선 후 빌드 시간 재기

폴더를 적지 않으면 지금 폴더(main, step2.2)를 잰다:

```bash
IMAGES="sensor-worker dashboard-api web" bash docker/measure.sh
```

**이렇게 보이면 성공**: (c) 소스 한 줄이 **1초 안팎**, (d) 부품 목록이 4장보다 짧다.

![개선 후 측정 결과](images/step22/t-measure-after.png)

결과 파일은 `out/measure/before/times.tsv`, `out/measure/now/times.tsv`에 남는다 (`out/`은 git에 올라가지 않는다). (c) · (d)만 나란히 보려면:

```bash
paste out/measure/before/times.tsv out/measure/now/times.tsv | cut -f1,4,5,11,12
```

왼쪽 두 숫자가 개선 전, 오른쪽 두 숫자가 개선 후다.

---

## 6. 소스만 바꿨을 때 다시 쓴 단계 보기

측정 때 남긴 빌드 기록에서 (c)의 줄별 결과만 뽑는다. 먼저 **개선 전**:

```bash
grep -E '^#[0-9]+ (\[|CACHED)' out/measure/before/logs/iot-dashboard-api-c.log | grep -v internal
```

![개선 전: pip install을 다시 함](images/step22/t-cached-before.png)

`CACHED`가 `WORKDIR` 하나뿐이다. `COPY`가 바뀌었으므로 그 아래 `pip install`을 다시 했다.

> 줄 순서는 `[2/4]`처럼 대괄호 안 숫자로 본다. Docker가 여러 줄을 한꺼번에 확인하기 때문에 기록 순서가 섞여 나올 때가 있다.

**개선 후**:

```bash
grep -E '^#[0-9]+ (\[|CACHED)' out/measure/now/logs/iot-dashboard-api-c.log | grep -v internal
```

![개선 후: 마지막 COPY만 다시 함](images/step22/t-cached-after.png)

**이렇게 보이면 성공**: `pip install` 줄 아래에 **`CACHED`**. 다시 한 것은 맨 아래 `COPY` 한 줄뿐이다.

> 개선 후 기록은 `[stage-0 4/6]`처럼 앞에 `stage-0`이 붙는다. 캐시 마운트(`--mount`)를 쓰면 BuildKit이 붙이는 이름이고 뜻은 같다.

web도 보고 싶으면 파일 이름만 `iot-web-c.log`로 바꾼다. 개선 후에는 `npm ci`가 `CACHED`이고 `COPY` · `npm run build` 두 줄만 다시 한다.

---

## 7. 부품 목록이 바뀌었을 때 내려받기를 건너뛰는지 보기

(d)의 빌드 기록에서 pip가 **내려받은 것**(`Downloading`)과 **보관함에서 꺼낸 것**(`Using cached`)을 센다:

```bash
for v in before now; do
  printf '%-7s 내려받음 %3s  보관함 %3s\n' $v \
    $(grep -c ' Downloading ' out/measure/$v/logs/iot-dashboard-api-d.log) \
    $(grep -c 'Using cached' out/measure/$v/logs/iot-dashboard-api-d.log)
done
```

**이렇게 보이면 성공**: 개선 후(`now`)는 내려받음 `0`.

![부품 파일을 보관함에서 꺼냄](images/step22/t-pipcache.png)

부품 목록이 바뀌면 설치 줄은 다시 실행된다(①만으로는 못 막음). ②가 있으면 **다시 실행해도 인터넷에서 받지 않는다**. 인터넷이 느릴수록 차이가 커진다.

---

## 8. 이미지 만들기

측정이 끝났으면 실제로 쓸 `:step2.2` 이미지 3개를 만든다:

```bash
IMAGES="sensor-worker dashboard-api web" bash docker/build.sh
```

빌드 캐시가 남아 있어 1분 안에 끝난다. **이렇게 보이면 성공** (맨 끝 세 줄):

![step2.2 이미지 3개](images/step22/t-build.png)

step2와 크기를 나란히 본다:

```bash
docker images --format '{{.Repository}}:{{.Tag}}  {{.Size}}' | grep -E 'iot-(sensor-worker|dashboard-api|web):step2(\.2)? '
```

![step2 · step2.2 크기](images/step22/t-sizes.png)

step2.2가 조금 작다 (예: dashboard-api 1.79GB → 1.73GB). step2는 pip · npm이 내려받은 파일 보관함(`/root/.cache/pip`, `/root/.npm`)이 이미지 안에 남았는데, 이제는 이미지 **밖**에 두기 때문이다. 크기 줄이기가 목적인 작업은 아니라서 차이는 작다.

---

## 9. 띄우기 · 확인

앱 3개는 `:step2.2`, 도구 이미지(`iot-local`)는 `:step2`로 띄운다:

```bash
TOOLS_TAG=step2 bash docker/up.sh
sleep 40
docker ps --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}'
```

**이렇게 보이면 성공**: sensor-worker · dashboard-api · web이 `:step2.2` 이미지로 `(healthy)`.

![step2.2 컨테이너](images/step22/t-ps.png)

> web은 `0.0.0.0:8080->8080/tcp`다 (step2는 `8080->80`). 2장 끝의 "함께 들어간 변경" 때문이다.

---

## 10. 화면 확인

**T2**에서 시뮬레이터를 띄운다 (시뮬레이터는 step2 이미지 그대로):

```bash
cd ~/iot-cloud/iot-app
docker run -it --rm --name simulator --network iot-net --env-file docker/env.docker iot-simulator:step2
```

1분쯤 기다린 뒤 브라우저에서 `http://localhost:8080`을 연다. **이렇게 보이면 성공**: 센서 6개 모두 정상, 그래프가 몇 초마다 늘어남.

![step2.2 대시보드](images/step22/t-web.png)

확인했으면 **T2**에서 `quit` 입력 후 Enter로 시뮬레이터를 끈다.

---

## 11. 자동 검증 (시나리오 16개)

시뮬레이터가 꺼진 상태에서 **T1**:

```bash
docker run --rm --name verify --network iot-net --env-file docker/env.docker iot-simulator:step2 python -m sim.verify
```

3분쯤 걸린다. **이렇게 보이면 성공**: 마지막 줄 `결과: 16개 중 16개 통과`.

![자동 검증 16/16](images/step22/t-verify.png)

---

## 12. Docker Hub에 올리기

step2 때와 같은 방법으로, 앱 3개만 `linux/amd64`로 빌드해 올린다. 태그는 `step2.2`와 `step2.2-<커밋>` 두 개가 붙는다.

```bash
docker login
IMAGES="sensor-worker dashboard-api web" bash docker/push.sh
```

**이렇게 보이면 성공**: 맨 끝에 3줄, 각각 `linux/amd64`.

![Docker Hub push](images/step22/t-push.png)

> 그림은 연습용 레지스트리(`localhost:5001`)에 올리며 찍은 화면이다. Docker Hub로 올리면 `localhost:5001` 자리에 `goungbast251`이 나온다.

올라간 이미지로 띄워 보기 (내 컴퓨터의 이미지 대신 Docker Hub에서 받음):

```bash
bash docker/down.sh
docker rmi goungbast251/iot-sensor-worker:step2.2 goungbast251/iot-dashboard-api:step2.2 goungbast251/iot-web:step2.2 2>/dev/null
IMAGE_PREFIX=goungbast251/ TOOLS_TAG=step2 bash docker/up.sh
sleep 40
docker ps --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}'
```

**이렇게 보이면 성공**: `goungbast251/iot-...:step2.2` 이미지로 3개가 `(healthy)`. 도구 컨테이너는 Docker Hub의 `goungbast251/iot-local:step2`를 받는다.

![Docker Hub 이미지로 띄움](images/step22/t-ps-registry.png)

Docker Hub 웹(`https://hub.docker.com/r/goungbast251/iot-web/tags`)에서도 `step2`, `step2.2`, `step2.2-<커밋>` 태그가 보이면 끝이다.

---

## 13. 끄기 · 정리

```bash
bash docker/down.sh
git worktree remove ../iot-app-step2
docker images --format '{{.Repository}}:{{.Tag}}' | grep ':measure-' | xargs -r docker rmi
```

`:step2` · `:step2.2` 이미지는 남긴다 (다음 단계의 "개선 전").

---

## 14. 문제 해결

#### P1. `the --mount option requires BuildKit`

BuildKit이 꺼져 있다. Docker Engine 23 이상은 기본으로 켜져 있다.

```bash
docker version --format '{{.Server.Version}}'
```

23보다 낮으면 앞에 `DOCKER_BUILDKIT=1`을 붙여 다시 한다: `DOCKER_BUILDKIT=1 IMAGES="sensor-worker dashboard-api web" bash docker/build.sh`.

#### P2. (c)에서 `pip install`이 `CACHED`가 아님

1. `git pull`을 안 해서 Dockerfile이 step2 그대로일 수 있다 → 3장의 확인 명령.
2. (c)가 아니라 (d) 기록을 봤을 수 있다 → 파일 이름 끝이 `-c.log`인지 확인.

#### P3. 측정 중에 멈췄는데 파일이 바뀐 채로 남은 것 같다

스크립트는 멈춰도 원래대로 돌려놓는다. 확인:

```bash
git status --short
git -C ../iot-app-step2 status --short
```

아무것도 안 나오면 정상. 무언가 나오면 `git restore <파일>`(옆 폴더는 `git -C ../iot-app-step2 restore <파일>`).

#### P4. `fatal: '../iot-app-step2' already exists`

전에 꺼내 둔 폴더가 있다. 그대로 써도 된다 (4장의 `measure.sh` 명령으로 바로 넘어감). 새로 꺼내려면 `git worktree remove --force ../iot-app-step2` 후 다시.

#### P5. `up.sh`에서 `Unable to find image 'iot-local:step2.2'`

`TOOLS_TAG=step2`를 빠뜨렸다. 이번에는 `iot-local`을 새로 만들지 않았으므로 `:step2.2`가 없다.

```bash
bash docker/down.sh
TOOLS_TAG=step2 bash docker/up.sh
```

#### P6. `docker: Error response from daemon: Conflict. The container name "/mosquitto" is already in use`

앞에서 띄운 컨테이너가 남아 있다. `bash docker/down.sh` 후 다시.

#### P7. `push.sh`에서 `denied: requested access to the resource is denied`

Docker Hub 로그인이 안 되어 있다. `docker login`으로 `goungbast251` 계정에 로그인 후 다시.

---

## 15. 결과 요약

작업 환경에서 같은 측정을 **3번** 해서 가운데 값을 적었다 (2026-11-17, 단위: 초). 노트북에서는 내려받기가 느린 만큼 (a) · (d)가 더 길고, ②의 효과가 더 크다.

| 이미지 | (a) 처음<br>전 → 후 | (b) 변경 없음<br>전 → 후 | (c) 소스 한 줄<br>전 → 후 | (d) 부품 목록<br>전 → 후 | (c) 다시 쓴 단계<br>전 → 후 | 크기<br>전 → 후 |
|---|---|---|---|---|---|---|
| sensor-worker | 23.4 → 20.9 | 0.3 → 0.4 | 12.8 → **0.5** | 12.6 → **8.0** | 1/4 → **5/6** | 1.72GB → 1.68GB |
| dashboard-api | 31.3 → 27.9 | 0.3 → 0.4 | 21.6 → **0.5** | 21.3 → **13.3** | 1/3 → **4/5** | 1.79GB → 1.73GB |
| web | 19.3 → 17.0 | 0.3 → 0.4 | 8.8 → **1.5** | 8.6 → **6.9** | 1/3 → **4/6** | 1.79GB → 1.73GB |
| **합계** | 74.0 → 65.8 | 0.9 → 1.2 | **43.2 → 2.5 (-94%)** | **42.5 → 28.2 (-34%)** | | |

- **(c) 소스 한 줄**: 설치 줄이 소스 복사보다 위로 가서 `CACHED`. 다시 하는 것은 마지막 `COPY`(web은 `COPY` + `npm run build`)뿐이다.
- **(d) 부품 목록**: 설치 줄은 다시 하지만, pip가 부품 파일을 하나도 내려받지 않았다 (sensor-worker 28개, dashboard-api 56개 모두 보관함에서).
- **(a) 처음 · (b) 변경 없음**: 거의 같다. 처음 빌드는 어차피 모든 줄을 실행한다.
- 기능은 그대로: healthy, 화면 정상, 자동 검증 **16/16**.
