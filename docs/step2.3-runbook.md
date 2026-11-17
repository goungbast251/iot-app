# step2.3 따라 하기: 앱 이미지 3개 크기 줄이기

step2.2까지 만든 앱 이미지 3개(sensor-worker · dashboard-api · web)의 Dockerfile을 고쳐 **이미지 크기를 줄인다.** 하는 일과 화면은 그대로이고, 이미지 안에 무엇이 들어가는지만 바뀐다.

> 이미지별 Dockerfile 변화 · 의미 · 크기만 짧게 보려면 [step2.3 요약](step2.3-summary.md).

| 컨테이너 | 개선 전 (로컬 / Docker Hub) | 개선 후 (로컬 / Docker Hub) |
|---|---|---|
| sensor-worker | `iot-sensor-worker:step2.2` / `goungbast251/iot-sensor-worker:step2.2` | `iot-sensor-worker:step2.3` / `goungbast251/iot-sensor-worker:step2.3` |
| dashboard-api | `iot-dashboard-api:step2.2` / `goungbast251/iot-dashboard-api:step2.2` | `iot-dashboard-api:step2.3` / `goungbast251/iot-dashboard-api:step2.3` |
| web | `iot-web:step2.2` / `goungbast251/iot-web:step2.2` | `iot-web:step2.3` / `goungbast251/iot-web:step2.3` |

"개선 전"은 바로 앞 단계(step2.2)다. 크기는 step2.2와 step2가 거의 같으므로(1.68 ~ 1.79GB) 맨 끝 [15. 결과 요약](#15-결과-요약)에 step2 크기도 함께 적었다.

도구 이미지 2개(`iot-local` 초기화 · 브리지, `iot-simulator` 시뮬레이터)는 고치지 않고 **step2 것을 그대로** 쓴다.

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. 고쳐 쓸 곳은 없다.
- 상자마다 **"이렇게 보이면 성공"** 그림이 있다. 내 화면과 같으면 다음으로 넘어간다.
- 다르면 그 자리에서 멈추고 [14. 문제 해결](#14-문제-해결)에서 같은 증상을 찾는다.

> 그림 속 화면은 2026-11-17에 이 문서의 명령을 그대로 실행해 찍은 **실제 화면**이다.
> 시간(초), 컨테이너 ID, 시각은 내 화면과 다를 수 있다. **모양과 굵은 글자**가 같으면 성공이다.
> 노란 글자(`← ...`)와 노란 테두리는 설명을 위해 덧붙인 것이다.
> [step2.2 안내서](step2.2-runbook.md)를 끝까지 해 봤다고 생각하고 쓴 문서다. 터미널 2개(T1 · T2), 레포 위치 `~/iot-cloud/iot-app`도 같다.

---

## 목차

- [0. 시작 전에](#0-시작-전에)
- [1. 왜 하나](#1-왜-하나)
- [2. 무엇이 바뀌었나](#2-무엇이-바뀌었나)
- [3. 코드 받기](#3-코드-받기)
- [4. 바탕 이미지 비교](#4-바탕-이미지-비교)
- [5. 개선 전 재기](#5-개선-전-재기)
- [6. 방법별로 재기](#6-방법별로-재기)
- [7. 이미지 안에 무엇이 남았나 보기](#7-이미지-안에-무엇이-남았나-보기)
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
| step2 도구 이미지 2개 | `docker images \| grep -E 'iot-(local\|simulator):step2 '` | `iot-local` · `iot-simulator` 2줄 |
| step2.2 앱 이미지 3개 (7 · 8장 비교용) | `docker images \| grep ':step2.2 '` | `iot-sensor-worker` · `iot-dashboard-api` · `iot-web` 3줄 |
| Docker Engine 23 이상 (BuildKit 기본) | `docker version --format '{{.Server.Version}}'` | 23 이상 숫자 |
| Docker Hub 로그인 (12장에서만) | `docker login` | `Login Succeeded` |

step2 이미지가 없으면 [step2 안내서 1장](step2-runbook.md), step2.2 이미지가 없으면 [step2.2 안내서 8장](step2.2-runbook.md#8-이미지-만들기)으로 먼저 만든다.

### 0.2 이번에 쓰는 스크립트 변수

step2.2와 같다. 스크립트 기본 태그가 `step2.3`으로 바뀌었을 뿐이다.

| 변수 | 쓰는 곳 | 뜻 |
|---|---|---|
| `IMAGES="sensor-worker dashboard-api web"` | `build.sh` · `measure.sh` · `push.sh` | 이 3개 이미지만 (이름에서 `iot-`를 뺀 것) |
| `TOOLS_TAG=step2` | `up.sh` | 도구 이미지 `iot-local`은 `:step2`를 씀 (앱 3개는 `:step2.3`) |

이번에 생기는 태그 · 폴더:

| 이름 | 만드는 곳 | 비고 |
|---|---|---|
| `iot-*:step2`, `iot-*:step2.2` | 앞 단계 | 개선 전. **지우지 않는다** (비교용) |
| `iot-*:step2.3` | 8장 | 개선 후 (앱 3개) |
| `iot-*:measure-before` · `-m1` · `-m2` · `-m3` · `-now` | 5 · 6장 | 측정할 때 생김. 13장에서 지운다 |
| `../iot-app-step2.2`, `../iot-app-m1`, `../iot-app-m2`, `../iot-app-m3` | 5 · 6장 | 옛 코드를 꺼내 둔 옆 폴더. 13장에서 지운다 |

---

## 1. 왜 하나

step2.2 이미지는 하나에 **1.7GB**쯤 된다. 그런데 실제로 우리 코드는 100KB도 안 되고, 화면 파일(html · js · css)은 1MB 남짓이다. 나머지는 실행에 쓰지 않는 것들이다.

| 이미지 안에 든 것 | 크기 | 실행에 필요한가 |
|---|---|---|
| 바탕 이미지 `python:3.12` · `node:22` (Debian 전체판: 컴파일러 · 개발용 라이브러리 · 각종 도구 포함) | 약 1.6GB | 대부분 아니다 |
| web: `npm ci`로 설치한 `node_modules` (화면을 **만드는** 도구 Vite 등) | 79MB | 아니다 (만들 때만) |
| 테스트 코드 · 개발용 부품 목록 · 설명서 · Dockerfile | 수십 KB | 아니다 |

이미지가 크면:

- **받는 시간이 길다.** Kubernetes(step3 · 4)는 새 노드에 Pod를 띄울 때마다 이미지를 받는다. 노드가 늘어나는 순간(자동 확장)에 이 시간만큼 늦게 뜬다.
- **저장 · 전송 비용이 든다.** 레지스트리(Docker Hub · ECR)와 노드 디스크를 차지한다.
- **필요 없는 프로그램이 많을수록 보안 점검 대상도 많다.** 쓰지도 않는 도구의 취약점이 이미지 검사에 잡힌다.

비유: 이사할 때 **공구함까지 통째로** 트럭에 싣는 대신, 가구를 다 조립한 다음 **가구만** 싣는다.

| 방법 | 하는 것 | 줄어드는 것 |
|---|---|---|
| ① 바탕 이미지 선택 | `python:3.12` → `python:3.12-alpine`, `node:22` → `node:22-alpine` | 바탕 이미지 1.6GB → 75MB · 239MB |
| ② 멀티 스테이지 | Dockerfile을 **두 단계**로: 1단계(작업대)에서 설치 · 빌드하고, 2단계(최종 이미지)에는 **결과물만** 복사. web은 2단계를 nginx로 | 만들 때만 쓰는 도구 (web의 node · `node_modules`) |
| ③ 빌드 재료 제외 | `.dockerignore`를 넓혀 테스트 · 문서 · 캐시 · 개발용 목록 · Docker 파일을 뺀다 | Docker로 보내는 재료, 이미지 안의 필요 없는 파일 |
| ④ web 2단계 바탕 더 작게 | `nginx-unprivileged:1.27-alpine` → `1.27-alpine-slim` (4장 비교에서 찾음) | nginx 추가 모듈 · 도구 (74MB → 20MB) |

![멀티 스테이지: 결과물만 최종 이미지로](images/step23/u-stages.png)

---

## 2. 무엇이 바뀌었나

방법마다 커밋을 하나씩 나눴다. 6장에서 이 커밋을 하나씩 꺼내 크기를 잰다.

| 커밋 | 방법 | 바뀐 파일 |
|---|---|---|
| `ba5f729` | (개선 전, step2.2) | |
| `a250eb2` | ① 바탕 이미지 alpine + 스크립트 기본 태그 `step2.3` | Dockerfile 3개, `docker/build.sh` · `up.sh` · `push.sh` · `measure.sh` |
| `1b59aa5` | ② 멀티 스테이지 | Dockerfile 3개, `services/web/nginx.conf` |
| `815fa9b` | ③ `.dockerignore` 넓힘 | `.dockerignore` |
| `278da36` | ④ web 2단계 바탕 `nginx-unprivileged:1.27-alpine-slim` | `services/web/Dockerfile` |

**sensor-worker · dashboard-api** (dashboard-api 예, 주석 빼고):

```dockerfile
# step2.2 (개선 전)                              # step2.3 (개선 후)
                                                 # ---- 1단계: build (최종 이미지에 안 들어감)
FROM python:3.12                                 FROM python:3.12-alpine AS build                 # ① alpine
                                                 RUN python -m venv --without-pip /opt/venv       # ② 부품 넣을 폴더
                                                 COPY .../requirements.txt /tmp/requirements.txt
                                                 RUN --mount=type=cache,target=/root/.cache/pip \
                                                     pip --python /opt/venv/bin/python install -r /tmp/requirements.txt
                                                 # ---- 2단계: 실행 (최종 이미지)
                                                 FROM python:3.12-alpine
WORKDIR /app                                     WORKDIR /app
ENV PYTHONUNBUFFERED=1                           ENV PATH=/opt/venv/bin:$PATH PYTHONUNBUFFERED=1  # ② 가상환경 먼저
RUN useradd --uid 10001 ... app                  RUN adduser -D -u 10001 -s /sbin/nologin app     # ① alpine에는 useradd 없음
COPY .../requirements.txt /app/requirements.txt
RUN --mount=type=cache,... pip install ...       COPY --from=build /opt/venv /opt/venv            # ② 설치 결과만 복사
COPY services/dashboard-api/ /app/               COPY services/dashboard-api/ /app/               # ③ tests 등은 빠짐
USER 10001                                       USER 10001
```

sensor-worker는 같은 방식에 `COPY schema/`가 들어간다. `HEALTHCHECK` · `CMD`는 그대로다.

**web**:

```dockerfile
# step2.2 (개선 전)                              # step2.3 (개선 후)
                                                 # ---- 1단계: build (최종 이미지에 안 들어감)
FROM node:22                                     FROM node:22-alpine AS build                     # ① alpine
WORKDIR /app                                     WORKDIR /app
ENV API_URL=http://dashboard-api:8000
COPY package.json package-lock.json /app/        COPY package.json package-lock.json /app/
RUN --mount=type=cache,... npm ci                RUN --mount=type=cache,... npm ci
RUN mkdir -p .../.vite-temp && chown ...
COPY services/web/ /app/                         COPY services/web/ /app/
RUN npm run build                                RUN npm run build                                # → /app/dist
                                                 # ---- 2단계: 실행 (최종 이미지)
                                                 FROM nginxinc/nginx-unprivileged:1.27-alpine-slim  # ② ④ 비루트 nginx
                                                 COPY services/web/nginx.conf /etc/nginx/conf.d/default.conf
                                                 COPY --from=build /app/dist /usr/share/nginx/html   # ② 화면 파일만
HEALTHCHECK ... node -e "fetch(...)"             HEALTHCHECK ... wget -q -O /dev/null http://127.0.0.1:8080/
USER 1000                                        USER 101
CMD npx vite preview --port 8080                 (CMD는 바탕 이미지 것: nginx)
```

| 결정 | 이유 |
|---|---|
| Python 바탕은 **alpine** (slim · distroless · chainguard 아님) | 4장: 같은 Dockerfile로 만들어 보니 가장 작다(136 · 184MB, slim은 239 · 291MB). distroless · chainguard는 바탕부터 alpine보다 크다. 우리 부품은 모두 alpine용으로 미리 컴파일된 파일(`musllinux` wheel)이 있어 컴파일러 없이 설치된다 (빌드 기록에 `Building wheel` 0건). 빌드 · 실행 · 자동 검증 16/16 확인 |
| Python 멀티 스테이지는 **가상환경(`/opt/venv`)째 복사** | 설치 결과가 한 폴더에 모여 있어 `COPY --from=build` 한 줄로 옮길 수 있다. 1 · 2단계 바탕 이미지가 같아야 한다(같은 Python · 같은 alpine) |
| `--without-pip` · `pip --python` | 가상환경 안에 pip를 또 넣지 않는다. 바탕 이미지의 pip로 설치하되 대상만 가상환경으로 |
| web 2단계는 **`nginxinc/nginx-unprivileged:1.27-alpine-slim`** | nginx 공식 비루트판. 처음부터 UID 101로 돌고 8080을 연다 → step2.1의 비루트 · 포트 8080을 그대로 지킨다. 개발용 Vite 미리보기 대신 운영용 웹 서버(step4 설계의 "web = nginx + React"와 같은 모양). 그중 가장 작은 `-alpine-slim`(④, 4장) |
| `/api` 넘기기는 `nginx.conf` | Vite 미리보기의 proxy(`API_URL`) 대신 nginx가 `/api/`를 `dashboard-api:8000`으로 넘긴다. `listen 80` → **`listen 8080`**으로 고침 |
| web HEALTHCHECK는 `wget` | 2단계에는 node가 없다. alpine에 기본으로 있는 `wget`으로 첫 화면을 받아 본다. `localhost` 대신 `127.0.0.1` (nginx가 IPv4에서만 받음) |
| step2.2의 명령 순서 · 캐시 마운트는 **1단계에 그대로** | 설치 줄이 소스 복사보다 위, `--mount=type=cache` 유지 → 소스 한 줄 재빌드는 여전히 1초 안팎 |

> **바뀐 점 (화면 · 주소는 그대로):** web 컨테이너 안의 실행 사용자가 `node(1000)` → `nginx(101)`로, 서버가 Vite 미리보기 → nginx로 바뀐다. 브라우저 주소 `http://localhost:8080`, `up.sh`의 `-p 8080:8080`은 그대로다.

**`.dockerignore` (③)**: step2의 최소판(비밀 정보 · `.git` · `.venv` · `node_modules`)에 아래를 더했다.

| 더한 것 | 예 |
|---|---|
| 테스트 | `**/tests`, `**/pytest.ini`, `**/.pytest_cache`, `schema/examples`, `schema/validate_examples.py` |
| 개발용 부품 목록 | `**/requirements-dev.txt` (pytest · moto 등) |
| 문서 | `docs`, `**/*.md` |
| 캐시 · 결과물 | `**/__pycache__`, `**/*.pyc`, `**/dist`, `out` |
| Docker · 배포 파일 | `**/Dockerfile`, `.dockerignore`, `docker`, `Jenkinsfile`, `scripts` |

> 자동 테스트(`docker/test.sh`)는 빌드 재료가 아니라 레포 폴더를 컨테이너에 직접 연결(`-v "$PWD":/src`)해서 돌리므로 영향이 없다.

---

## 3. 코드 받기

**T1**에서:

```bash
cd ~/iot-cloud/iot-app
git switch main
git pull
grep -c " AS build" services/sensor-worker/Dockerfile services/dashboard-api/Dockerfile services/web/Dockerfile
```

**이렇게 보이면 성공** (3개 모두 `1`):

![코드 받기 확인](images/step23/u-check.png)

---

## 4. 바탕 이미지 비교

Dockerfile의 `FROM` 줄(바탕 이미지)을 무엇으로 하느냐가 크기를 가장 크게 좌우한다. 이 장에서는 후보를 모두 받아 크기를 보고(4.1), 후보마다 우리 앱에 쓸 수 있는지 따져 본 뒤(4.2), **지금 Dockerfile에서 바탕 이미지 줄만 바꿔** 우리 이미지를 직접 만들어 비교한다(4.3).

고르는 기준: **기능 · 코드가 그대로 돌아가는 것 중 가장 작은 것.**

### 4.1 후보 받기

`python:3.12` · `node:22`는 step2에서 이미 받아 두었다. 나머지를 받는다 (1 ~ 3분):

```bash
docker pull python:3.12-slim
docker pull python:3.12-alpine
docker pull gcr.io/distroless/python3-debian12
docker pull cgr.dev/chainguard/python:latest
docker pull node:22-slim
docker pull node:22-alpine
docker pull nginxinc/nginx-unprivileged:1.27
docker pull nginxinc/nginx-unprivileged:1.27-alpine
docker pull nginxinc/nginx-unprivileged:1.27-alpine-slim
docker images --format '{{.Repository}}:{{.Tag}}  {{.Size}}' | grep -E '^(python|node|nginxinc/nginx-unprivileged|gcr.io/distroless/python3-debian12|cgr.dev/chainguard/python):' | sort
```

**이렇게 보이면 성공** (노란 테두리가 고른 것):

![바탕 이미지 후보 크기](images/step23/u-bases.png)

> `docker pull`에서 `toomanyrequests`가 나오면 [P8](#p8-docker-pull에서-toomanyrequests)을 본다.

### 4.2 후보별 특징

**Python (sensor-worker · dashboard-api)**

| 바탕 이미지 | 크기 | 무엇인가 | 우리 앱에 쓸 수 있나 |
|---|---|---|---|
| `python:3.12` | 1.62GB | Debian 전체판. 컴파일러(gcc) · 개발용 라이브러리 · git 등 도구가 다 들어 있다 (step2 ~ 2.2) | 된다. 너무 크다 |
| `python:3.12-slim` | 179MB | Debian 최소판. 도구를 뺐다 | 된다 (4.3) |
| **`python:3.12-alpine`** | **74.8MB** | Alpine 리눅스 + Python. 처음부터 작게 만든 리눅스. C 라이브러리가 Debian과 다르다(glibc 대신 musl) | **된다 (4.3, 자동 검증 16/16). 고름** |
| `gcr.io/distroless/python3-debian12` | 80.3MB | Google의 "distroless": 셸(sh) · 패키지 관리자도 없이 Python만 | alpine보다 크다. Python이 **3.11**(우리는 3.12), 셸이 없어 `adduser` 같은 `RUN`을 쓸 수 없다 → 제외 |
| `cgr.dev/chainguard/python:latest` | 106MB | Chainguard(Wolfi 리눅스): 셸 · pip 없음 | alpine보다 크다. 무료판은 `latest`만 있어 Python 버전이 바뀐다(받은 날 3.15) → 태그 고정 원칙과 맞지 않아 제외 |

**web 1단계 (화면 파일을 만드는 node)**

| 바탕 이미지 | 크기 | 비고 |
|---|---|---|
| `node:22` | 1.64GB | Debian 전체판 |
| `node:22-slim` | 329MB | Debian 최소판 |
| **`node:22-alpine`** | **239MB** | **고름.** 1단계는 최종 이미지에 들어가지 않으므로 **무엇을 써도 최종 크기는 같다**(4.3). 빌드할 때 받는 양 · 디스크만 줄어든다 |

**web 2단계 (화면 파일을 주는 nginx, 최종 이미지)**

| 바탕 이미지 | 크기 | 비고 |
|---|---|---|
| `nginxinc/nginx-unprivileged:1.27` | 279MB | Debian판. `wget`이 없어 지금 HEALTHCHECK를 `curl`로 바꿔야 한다 |
| `nginxinc/nginx-unprivileged:1.27-alpine` | 73.7MB | Alpine판. 추가 모듈(njs · 이미지 필터 · geoip · xslt)이 들어 있다 (② `1b59aa5`에서 처음 쓴 것) |
| **`nginxinc/nginx-unprivileged:1.27-alpine-slim`** | **19.5MB** | **고름 (④).** nginx 본체만. 추가 모듈은 없지만 우리 `nginx.conf`는 기본 기능(정적 파일 · `proxy_pass` · `resolver` · `try_files`)만 쓴다. `wget` 있음 |

> 모두 root가 아닌 사용자(우리 Python 이미지는 `adduser`로 만든 10001, nginx 비루트판은 101)로 돈다.
> 셸이 없는 distroless · chainguard를 쓰려면 사용자 만들기를 1단계로 옮기고 HEALTHCHECK도 다시 써야 해서 Dockerfile이 크게 바뀐다. 크기 이득도 없으므로 만들어 보지 않았다.

### 4.3 바탕만 바꿔 우리 이미지 만들어 보기

**지금 Dockerfile**(3장에서 받은 것)을 그대로 두고, `sed`로 바탕 이미지 줄만 바꾼 복사본을 `/tmp`에 만들어 빌드한다. 태그는 `:base-<바탕>`. 레포 파일은 바뀌지 않는다.

Python 2개 × 바탕 3개 (Debian판에는 `adduser -D` 대신 `useradd`를 쓰므로 그 줄도 바꿈):

```bash
for b in python:3.12 python:3.12-slim python:3.12-alpine; do
  case $b in
    *alpine) u='s#^x#x#' ;;
    *) u='s#^RUN adduser -D -u 10001 -s /sbin/nologin app#RUN useradd --uid 10001 --user-group --create-home --shell /usr/sbin/nologin app#' ;;
  esac
  for n in sensor-worker dashboard-api; do
    sed -e "s#^FROM python:3.12-alpine#FROM $b#" -e "$u" services/$n/Dockerfile > /tmp/$n.Dockerfile
    docker build -q -f /tmp/$n.Dockerfile -t iot-$n:base-${b#python:} . > /dev/null && echo "iot-$n:base-${b#python:} 완료"
  done
done
```

web 2단계 바탕 3개, web 1단계 바탕 3개:

```bash
for b in 1.27 1.27-alpine 1.27-alpine-slim; do
  sed "s#^FROM nginxinc/nginx-unprivileged:.*#FROM nginxinc/nginx-unprivileged:$b#" services/web/Dockerfile > /tmp/web.Dockerfile
  docker build -q -f /tmp/web.Dockerfile -t iot-web:base-nginx-$b . > /dev/null && echo "iot-web:base-nginx-$b 완료"
done
for b in 22 22-slim 22-alpine; do
  sed "s#^FROM node:22-alpine AS build#FROM node:$b AS build#" services/web/Dockerfile > /tmp/web.Dockerfile
  docker build -q -f /tmp/web.Dockerfile -t iot-web:base-node-$b . > /dev/null && echo "iot-web:base-node-$b 완료"
done
```

`... 완료`가 12줄 나오면 된다 (3 ~ 6분). 크기를 나란히 본다:

```bash
docker images --format '{{.Repository}}:{{.Tag}}  {{.Size}}' | grep ':base-' | sort
```

**이렇게 보이면 성공**:

![바탕만 바꿔 만든 이미지 크기](images/step23/u-basecmp.png)

실제로 돌아가는지 간단히 확인한다. Python은 앱 코드를 불러와 보고 실행 사용자를 찍는다. web은 혼자 띄워 화면(200)과 HEALTHCHECK를 본다 (35초 기다림 × 3):

```bash
for t in base-3.12 base-3.12-slim base-3.12-alpine; do for n in sensor-worker dashboard-api; do
  printf '%-14s %-17s ' $n $t; docker run --rm iot-$n:$t sh -c 'python -c "import app.main" && echo "import ok $(id -un)($(id -u))"'
done; done
for t in base-nginx-1.27 base-nginx-1.27-alpine base-nginx-1.27-alpine-slim; do
  docker run -d --name tw -p 18080:8080 iot-web:$t > /dev/null; sleep 35
  printf '%-28s %s 화면=%s\n' $t "$(docker inspect -f '{{.State.Health.Status}}' tw)" "$(curl -s -o /dev/null -w '%{http_code}' localhost:18080/)"
  docker rm -f tw > /dev/null
done
```

Python 6줄이 모두 `import ok app(10001)`, web은 아래처럼 나오면 된다:

```text
base-nginx-1.27              starting 화면=200      ← Debian판은 wget이 없어 HEALTHCHECK가 통과하지 못한다
base-nginx-1.27-alpine       healthy 화면=200
base-nginx-1.27-alpine-slim  healthy 화면=200
```

**결과 (작업 환경, 2026-11-17)**

| 이미지 | 바탕 이미지 | 만든 이미지 크기 | 확인한 것 |
|---|---|---|---|
| sensor-worker | `python:3.12` / `-slim` / **`-alpine`** | 1.66GB / 239MB / **136MB** | 3개 모두 코드 불러오기 · `app(10001)`. alpine은 9 ~ 11장 전체(healthy · 화면 · 자동 검증 16/16) |
| dashboard-api | `python:3.12` / `-slim` / **`-alpine`** | 1.72GB / 291MB / **184MB** | 같음 |
| web (2단계) | `nginx-unprivileged:1.27` / `-alpine` / **`-alpine-slim`** | 280MB / 74MB / **19.8MB** | Debian판은 HEALTHCHECK 실패(wget 없음), alpine 2개는 healthy · 화면 200. alpine-slim은 9 ~ 11장 전체 |
| web (1단계) | `node:22` / `-slim` / **`-alpine`** | 19.8MB / 19.8MB / **19.8MB** | 최종 크기 같음 (1단계는 최종 이미지에 안 들어감) |

**고른 것: Python `python:3.12-alpine`, web 1단계 `node:22-alpine`, web 2단계 `nginx-unprivileged:1.27-alpine-slim`** — 기능 · 코드가 그대로 돌아가는 것 중 가장 작다.

- Python 부품은 모두 alpine용으로 미리 컴파일된 파일(`musllinux` wheel)이 있어 컴파일러 없이 설치된다 (빌드 기록에 `Building wheel` 0건).
- 주의: 나중에 alpine용 파일이 없는 부품을 추가하면 1단계에 컴파일 도구를 설치하거나(`apk add gcc musl-dev`) `-slim`으로 바꾼다. nginx 추가 모듈(njs 등)이 필요해지면 `-alpine`으로 바꾼다.

비교용 이미지는 13장에서 지운다.

---

## 5. 개선 전 재기

step2.2 때와 같은 측정 스크립트로 잰다. 이번에는 **크기 열**과 새로 생긴 **보낸 재료(a) 열**을 주로 본다.

step2.2 코드를 옆 폴더에 꺼낸다 (main은 그대로 둔다):

```bash
git worktree add ../iot-app-step2.2 ba5f729
```

`Preparing worktree (detached HEAD ba5f729)`가 나오면 성공. 그 폴더의 Dockerfile로 3개를 잰다:

```bash
IMAGES="sensor-worker dashboard-api web" bash docker/measure.sh ../iot-app-step2.2 before
```

**2 ~ 5분** 걸린다 (인터넷 속도에 따라 다름). (a) ~ (d)의 뜻은 [step2.2 안내서 4장](step2.2-runbook.md#4-개선-전-빌드-시간-재기)과 같다.

| 새 열 | 뜻 |
|---|---|
| 크기 | 만든 이미지 크기. 1GB 이상은 GB, 아래는 MB (`docker images`와 같은 단위) |
| 보낸 재료(a) | `docker build` 맨 끝 `.`(레포 폴더)에서 Docker로 **실제로 보낸** 파일 크기. 빌드 기록의 `transferring context:` 줄 |

**이렇게 보이면 성공** (숫자는 컴퓨터마다 다르다):

![개선 전 측정 결과](images/step23/u-measure-before.png)

---

## 6. 방법별로 재기

방법을 하나씩 더한 커밋을 꺼내 차례로 잰다. 한 번에 **1 ~ 3분**씩 걸린다.

**① 바탕 이미지 alpine** (`a250eb2`):

```bash
git worktree add ../iot-app-m1 a250eb2
IMAGES="sensor-worker dashboard-api web" bash docker/measure.sh ../iot-app-m1 m1
```

![① 바탕 이미지 측정 결과](images/step23/u-measure-m1.png)

**이렇게 보이면 성공**: 크기가 **GB → MB**로 내려간다. web은 아직 349MB다 (node와 `node_modules`가 남아 있음).

**② 멀티 스테이지** (`1b59aa5`):

```bash
git worktree add ../iot-app-m2 1b59aa5
IMAGES="sensor-worker dashboard-api web" bash docker/measure.sh ../iot-app-m2 m2
```

![② 멀티 스테이지 측정 결과](images/step23/u-measure-m2.png)

**이렇게 보이면 성공**: web이 **349MB → 74MB**. Python 이미지는 13MB씩 줄어든다.

> Python은 ②로 줄어드는 양이 작다. alpine에서 부품을 미리 컴파일된 파일로 받아 컴파일러가 필요 없으니, 1단계에만 두고 버릴 도구가 별로 없기 때문이다. 나중에 컴파일이 필요한 부품이 생기면(`apk add gcc ...`) 그 도구는 1단계에만 남으므로 ②의 효과가 커진다.
> 단계 수(`CACHED(c)`의 `/8`, `/7`)가 늘어난 것은 1단계 · 2단계 줄을 함께 세기 때문이다.

**③ 빌드 재료 제외** (`815fa9b`):

```bash
git worktree add ../iot-app-m3 815fa9b
IMAGES="sensor-worker dashboard-api web" bash docker/measure.sh ../iot-app-m3 m3
```

![③ 빌드 재료 제외 측정 결과](images/step23/u-measure-m3.png)

**이렇게 보이면 성공**: **보낸 재료(a)**가 줄어든다 (sensor-worker 52 → 30kB, dashboard-api 28 → 15kB). 이미지 크기 차이는 KB 단위라 열에는 그대로 136 · 184 · 74MB로 보인다.

> 보낸 재료가 처음부터 수십 KB뿐인 이유: BuildKit(Docker 23부터 기본)은 레포 폴더 전체가 아니라 **Dockerfile의 `COPY`에 적힌 폴더만** 보낸다. 그래서 `docs`(그림 약 12MB)는 원래도 보내지 않았다. ③은 `COPY services/<이름>/`에 딸려 가던 테스트 · 설명서 · Dockerfile을 뺀 것이다. 예전 방식(BuildKit 없이)으로 빌드하는 곳이나 `COPY . .`처럼 폴더 전체를 복사하는 Dockerfile에서는 ③의 차이가 훨씬 크다.

**④ web 2단계 바탕 alpine-slim** (지금 main = step2.3 최종, 폴더를 적지 않으면 지금 폴더를 잼):

```bash
IMAGES="sensor-worker dashboard-api web" bash docker/measure.sh
```

![④ web 2단계 alpine-slim 측정 결과](images/step23/u-measure-now.png)

**이렇게 보이면 성공**: web이 **74MB → 20MB**. Python 2개는 Dockerfile이 그대로라 크기도 그대로다 (시간 차이는 측정할 때마다 생기는 오차).

결과 파일은 `out/measure/before` · `m1` · `m2` · `m3` · `now`의 `times.tsv`에 남는다. 크기 열만 나란히 보려면:

```bash
for v in before m1 m2 m3 now; do printf '%-7s' $v; cut -f7 out/measure/$v/times.tsv | tail -n +2 | tr '\n' ' '; echo; done
```

`before  1.68GB 1.73GB 1.73GB` → `now  136MB 184MB 20MB` 순서(sensor-worker · dashboard-api · web)로 나오면 된다.

---

## 7. 이미지 안에 무엇이 남았나 보기

`docker history`는 이미지를 만든 줄마다 크기를 보여 준다. web을 step2.2와 step2.3으로 비교한다:

```bash
docker history --format 'table {{.Size}}\t{{.CreatedBy}}' iot-web:step2.2 | head -8
docker history --format 'table {{.Size}}\t{{.CreatedBy}}' iot-web:step2.3 | head -6
```

> step2.3 이미지가 아직 없으면 8장의 `build.sh`를 먼저 하고 돌아온다.

![web 이미지 층 비교](images/step23/u-history.png)

**이렇게 보이면 성공**: step2.2에는 `npm ci` 줄(79MB)이 있고, step2.3에는 **`npm ci` 줄이 아예 없다.** 1단계에서 한 일은 최종 이미지 기록에 남지 않고, `COPY /app/dist` 한 줄(279kB)로만 들어온다.

③으로 빠진 파일은 컨테이너 안의 `/app`을 보면 알 수 있다:

```bash
docker run --rm --entrypoint ls iot-dashboard-api:step2.2 /app
docker run --rm --entrypoint ls iot-dashboard-api:step2.3 /app
docker run --rm --entrypoint sh iot-web:step2.3 -c 'ls -R /usr/share/nginx/html; which node || echo "node 없음"'
```

![이미지 안 파일 비교](images/step23/u-files.png)

**이렇게 보이면 성공**: step2.3의 `/app`에는 `app`(코드)과 `requirements.txt`뿐이다. web 이미지에는 화면 파일(html · js · css)만 있고 **node가 없다.**

---

## 8. 이미지 만들기

실제로 쓸 `:step2.3` 이미지 3개를 만든다:

```bash
IMAGES="sensor-worker dashboard-api web" bash docker/build.sh
```

빌드 캐시가 남아 있어 1분 안에 끝난다. **이렇게 보이면 성공** (맨 끝 세 줄):

![step2.3 이미지 3개](images/step23/u-build.png)

step2 · step2.2와 크기를 나란히 본다:

```bash
docker images --format '{{.Repository}}:{{.Tag}}  {{.Size}}' | grep -E 'iot-(sensor-worker|dashboard-api|web):step2(\.[23])? ' | sort
```

![step2 · step2.2 · step2.3 크기](images/step23/u-sizes.png)

web은 step2의 약 1/90(1.79GB → 19.8MB)이 됐다.

---

## 9. 띄우기 · 확인

앱 3개는 `:step2.3`, 도구 이미지(`iot-local`)는 `:step2`로 띄운다:

```bash
TOOLS_TAG=step2 bash docker/up.sh
sleep 40
docker ps --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}'
```

**이렇게 보이면 성공**: sensor-worker · dashboard-api · web이 `:step2.3` 이미지로 `(healthy)`, web은 `0.0.0.0:8080->8080/tcp`.

![step2.3 컨테이너](images/step23/u-ps.png)

바탕 이미지가 바뀌었으므로 **실행 사용자(step2.1)가 그대로인지** 다시 본다 ([step2.1 안내서](step2.1-runbook.md)와 같은 명령):

```bash
for c in sensor-worker dashboard-api web; do
  printf '%-14s %-26s USER=%-7s exec=%-12s PID1=%s\n' "$c" "$(docker inspect -f '{{.Config.Image}}' $c)" "[$(docker inspect -f '{{.Config.User}}' $c)]" "$(docker exec $c id -un)($(docker exec $c id -u))" "$(docker exec $c awk '/^Uid:/{print $2}' /proc/1/status)"
done
docker exec sensor-worker touch /app/x; docker exec web touch /usr/share/nginx/html/x
curl -s -o /dev/null -w '%{http_code}\n' http://localhost:8080/api/sensors
```

**이렇게 보이면 성공**:

- `root(0)`가 없다. sensor-worker · dashboard-api는 `app(10001)`, web은 **`nginx(101)`** (step2.2는 `node(1000)`)
- 앱 파일 쓰기는 둘 다 `Permission denied`
- 마지막 줄 `200` (web의 nginx가 `/api`를 dashboard-api로 넘김)

![실행 사용자 · 쓰기 거부 · /api](images/step23/u-users.png)

---

## 10. 화면 확인

**T2**에서 시뮬레이터를 띄운다 (시뮬레이터는 step2 이미지 그대로):

```bash
cd ~/iot-cloud/iot-app
docker run -it --rm --name simulator --network iot-net --env-file docker/env.docker iot-simulator:step2
```

1분쯤 기다린 뒤 브라우저에서 `http://localhost:8080`을 연다. **이렇게 보이면 성공**: 센서 6개 모두 정상, 그래프가 몇 초마다 늘어남. 서버가 nginx로 바뀌었지만 화면은 step2.2와 같다.

![step2.3 대시보드](images/step23/u-web.png)

> 예전 화면이 보이거나 비어 있으면 `Ctrl + Shift + R`(강력 새로고침).

확인했으면 **T2**에서 `quit` 입력 후 Enter로 시뮬레이터를 끈다.

---

## 11. 자동 검증 (시나리오 16개)

시뮬레이터가 꺼진 상태에서 **T1**:

```bash
docker run --rm --name verify --network iot-net --env-file docker/env.docker iot-simulator:step2 python -m sim.verify
```

3분쯤 걸린다. **이렇게 보이면 성공**: 마지막 줄 `결과: 16개 중 16개 통과`.

![자동 검증 16/16](images/step23/u-verify.png)

---

## 12. Docker Hub에 올리기

step2.2 때와 같은 방법으로, 앱 3개만 `linux/amd64`로 빌드해 올린다. 태그는 `step2.3`과 `step2.3-<커밋>` 두 개가 붙는다.

```bash
docker login
IMAGES="sensor-worker dashboard-api web" bash docker/push.sh
```

**이렇게 보이면 성공**: 맨 끝에 3줄, 각각 `linux/amd64`. 크기가 작아져 올리는 시간도 step2.2보다 훨씬 짧다.

![Docker Hub push](images/step23/u-push.png)

> 그림은 연습용 레지스트리(`localhost:5001`)에 올리며 찍은 화면이다. Docker Hub로 올리면 `localhost:5001` 자리에 `goungbast251`이 나온다.

올라간 이미지로 띄워 보기 (내 컴퓨터의 이미지 대신 Docker Hub에서 받음):

```bash
bash docker/down.sh
docker rmi goungbast251/iot-sensor-worker:step2.3 goungbast251/iot-dashboard-api:step2.3 goungbast251/iot-web:step2.3 2>/dev/null
IMAGE_PREFIX=goungbast251/ TOOLS_TAG=step2 bash docker/up.sh
sleep 40
docker ps --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}'
```

**이렇게 보이면 성공**: `goungbast251/iot-...:step2.3` 이미지로 3개가 `(healthy)`. 도구 컨테이너는 Docker Hub의 `goungbast251/iot-local:step2`를 받는다.

![Docker Hub 이미지로 띄움](images/step23/u-ps-registry.png)

Docker Hub 웹(`https://hub.docker.com/r/goungbast251/iot-web/tags`)에서 `step2.3` 태그의 크기(압축)가 `step2`보다 훨씬 작게(예: web 466MB → 약 6MB) 보이면 끝이다.

---

## 13. 끄기 · 정리

```bash
bash docker/down.sh
git worktree remove ../iot-app-step2.2
git worktree remove ../iot-app-m1
git worktree remove ../iot-app-m2
git worktree remove ../iot-app-m3
docker images --format '{{.Repository}}:{{.Tag}}' | grep -E ':(measure|base)-' | xargs -r docker rmi
```

`:step2` · `:step2.2` · `:step2.3` 이미지는 남긴다 (다음 단계 step2.4는 `:step2.3` 위에서 한다).

4장에서 비교용으로만 받은 바탕 이미지는 지워도 된다 (지금 쓰는 `python:3.12-alpine` · `node:22-alpine` · `nginxinc/nginx-unprivileged:1.27-alpine-slim`은 남긴다):

```bash
docker rmi python:3.12-slim gcr.io/distroless/python3-debian12 cgr.dev/chainguard/python:latest node:22-slim nginxinc/nginx-unprivileged:1.27 nginxinc/nginx-unprivileged:1.27-alpine
```

---

## 14. 문제 해결

#### P1. `/bin/sh: useradd: not found`

alpine 바탕 이미지에는 `useradd`가 없다. `git pull`을 안 해서 Dockerfile이 step2.2 그대로인데 바탕 이미지만 손으로 바꿨을 때 난다. 3장의 `git pull`과 확인 명령을 다시 한다 (지금 Dockerfile은 `adduser -D -u 10001`).

#### P2. web이 바로 꺼짐: `bind() to 0.0.0.0:80 failed (13: Permission denied)`

`nginx.conf`가 옛 내용(`listen 80`)이다. 비루트(101)는 1024 아래 포트를 열 수 없다.

```bash
grep listen services/web/nginx.conf
```

`listen 8080;`이 아니면 `git pull` 후 8장부터 다시.

#### P3. 화면은 뜨는데 숫자 · 그래프가 비어 있음, `/api`가 `502`

nginx가 `/api`를 넘길 dashboard-api가 없거나 아직 준비 중이다.

```bash
docker ps --format '{{.Names}} {{.Status}}' | grep dashboard-api
docker logs web 2>&1 | tail -5
```

dashboard-api가 `(healthy)`가 될 때까지 기다린 뒤 새로고침. dashboard-api가 없으면 `bash docker/down.sh` 후 9장을 다시 한다.

#### P4. web이 `(unhealthy)`

HEALTHCHECK가 `wget`으로 `127.0.0.1:8080`을 확인한다. 직접 해 본다:

```bash
docker exec web wget -q -O /dev/null http://127.0.0.1:8080/ && echo OK
```

`OK`가 안 나오면 P2를 확인한다.

#### P5. `up.sh`에서 `Unable to find image 'iot-local:step2.3'`

`TOOLS_TAG=step2`를 빠뜨렸다. 이번에는 `iot-local`을 새로 만들지 않았으므로 `:step2.3`이 없다.

```bash
bash docker/down.sh
TOOLS_TAG=step2 bash docker/up.sh
```

#### P6. `fatal: '../iot-app-step2.2' already exists` (`iot-app-m1` · `iot-app-m2` · `iot-app-m3`도 같음)

전에 꺼내 둔 폴더가 있다. 그대로 써도 된다 (바로 `measure.sh` 명령으로 넘어감). 새로 꺼내려면 `git worktree remove --force ../iot-app-step2.2` 후 다시.

#### P7. `docker: Error response from daemon: Conflict. The container name "/mosquitto" is already in use`

앞에서 띄운 컨테이너가 남아 있다. `bash docker/down.sh` 후 다시.

#### P8. `docker pull`에서 `toomanyrequests`

Docker Hub가 로그인하지 않은 사용자의 내려받기 횟수를 제한한다. `docker login`으로 로그인한 뒤 다시 하거나, 몇 분 기다렸다가 다시 한다.

#### P9. `push.sh`에서 `denied: requested access to the resource is denied`

Docker Hub 로그인이 안 되어 있다. `docker login`으로 `goungbast251` 계정에 로그인 후 다시.

---

## 15. 결과 요약

작업 환경에서 같은 측정을 **3번** 해서 가운데 값을 적었다 (2026-11-17). 크기는 매번 같다.

### 방법별 이미지 크기

| 이미지 | step2 (참고) | 개선 전 step2.2 | ① 바탕 alpine | ② + 멀티 스테이지 | ③ + 재료 제외 | ④ + web nginx alpine-slim = **step2.3** | step2.2 대비 |
|---|---|---|---|---|---|---|---|
| sensor-worker | 1.72GB | 1.68GB | 149MB | 136MB | 136MB | **136MB** | -92% |
| dashboard-api | 1.79GB | 1.73GB | 197MB | 184MB | 184MB | **184MB** | -89% |
| web | 1.79GB | 1.73GB | 349MB | 74MB | 74MB | **19.8MB** | -99% |
| **합계** | 5.30GB | 5.14GB | 695MB | 394MB | 394MB | **340MB** | **-93%** |

- **① 바탕 이미지**가 가장 크게 줄였다 (합계 5.14GB → 695MB). 바탕 이미지 자체가 1.6GB → 75MB · 239MB다.
- **② 멀티 스테이지**는 web에서 효과가 크다 (349 → 74MB): node · `node_modules`가 최종 이미지에서 빠지고 nginx만 남는다. Python은 13MB씩.
- **③ 재료 제외**는 크기 차이가 KB 단위다 (sensor-worker -70kB, dashboard-api -33kB). 대신 이미지 안의 테스트 · 개발용 목록 · Dockerfile이 빠졌다 (7장).
- **④ web 2단계 바탕**을 nginx 본체만 든 `-alpine-slim`으로 바꿔 web이 74 → 19.8MB가 됐다 (4장 비교에서 찾음).

Docker Hub에 올라가는 크기(압축): step2 454 · 477 · 466MB → step2.3 **37 · 49 · 5.5MB**.

### 바탕 이미지 비교 (4장 요약)

같은 Dockerfile에서 바탕 이미지 줄만 바꿔 만든 크기다 (4.3).

| 자리 | 후보 (만든 이미지 크기) | 고른 것 | 이유 |
|---|---|---|---|
| Python 2개 | `python:3.12` (1.66 · 1.72GB) / `-slim` (239 · 291MB) / **`-alpine` (136 · 184MB)** | `python:3.12-alpine` | 가장 작고 기능 그대로 (16/16). distroless(80.3MB, Python 3.11) · chainguard(106MB, 버전 고정 불가)는 바탕부터 alpine(74.8MB)보다 크다 |
| web 1단계 | `node:22` / `-slim` / **`-alpine`** (최종 모두 19.8MB) | `node:22-alpine` | 최종 크기는 같고, 빌드할 때 받는 양이 가장 적다 (239MB) |
| web 2단계 | `nginx-unprivileged:1.27` (280MB) / `-alpine` (74MB) / **`-alpine-slim` (19.8MB)** | `nginx-unprivileged:1.27-alpine-slim` | 가장 작고 기능 그대로 (16/16). Debian판은 `wget`이 없어 HEALTHCHECK 실패 |

> 주의: alpine은 C 라이브러리(musl)가 Debian(glibc)과 다르다. 나중에 alpine용 파일이 없는 부품을 추가하면 1단계에서 컴파일 도구를 설치하거나 `-slim`으로 바꾼다. 그때도 멀티 스테이지(②) 덕분에 컴파일 도구는 최종 이미지에 들어가지 않는다. nginx 추가 모듈(njs 등)이 필요해지면 `-alpine-slim` → `-alpine`.

### 빌드 시간 (단위: 초, 3개 합계)

| 경우 | 개선 전 step2.2 | ① | ② | ③ | ④ = step2.3 |
|---|---|---|---|---|---|
| (a) 처음 | 62.3 | 41.3 | 37.8 | 37.6 | **34.1** |
| (b) 변경 없음 | 0.9 | 0.9 | 0.9 | 0.9 | 1.1 |
| (c) 소스 한 줄 | 2.0 | 2.1 | 1.9 | 1.9 | **2.2** |
| (d) 부품 목록 | 23.4 | 26.3 | 23.9 | 23.2 | 23.7 |

| 이미지 | (a) 전 → 후 | (c) 전 → 후 | (d) 전 → 후 | 보낸 재료(a) 전 → 후 |
|---|---|---|---|---|
| sensor-worker | 19.2 → 11.5 | 0.4 → 0.4 | 7.0 → 7.8 | 52.51kB → 30.42kB |
| dashboard-api | 27.7 → 17.4 | 0.4 → 0.6 | 10.8 → 13.1 | 27.80kB → 15.07kB |
| web | 15.4 → 5.2 | 1.2 → 1.2 | 5.6 → 2.8 | 76.41kB → 69.22kB |

- **(a) 처음**이 짧아졌다 (합계 62.3 → 34.1초). 만든 이미지를 저장하는 양이 줄었고, web은 node_modules 층을 최종 이미지로 내보내지 않는다. ③ → ④에서 Python 쪽이 줄어든 것은 Dockerfile 변경이 없으므로 측정 오차다.
- **(c) 소스 한 줄**은 step2.2의 개선이 그대로 유지된다 (설치 줄 `CACHED`, 1초 안팎이고 차이는 오차 범위). web은 `npm run build`까지 다시 하지만, 주석 한 줄은 화면 파일 결과를 바꾸지 않으므로 2단계의 `COPY --from=build`는 `CACHED`다.
- **(d) 부품 목록**은 Python에서 1 ~ 2초 늘었다 (alpine용 부품 파일을 받아 설치하는 시간 차이). web은 줄었다.
- 기능은 그대로: healthy, 비루트(10001 · 10001 · 101), 화면 정상, 자동 검증 **16/16**, 레지스트리에서 받은 이미지로도 healthy.
