# step2.3 요약: 앱 이미지 3개 크기 줄이기 (멀티 스테이지 + 바탕 이미지 선택)

자세한 따라 하기 · 측정 방법 · 그림은 [step2.3 안내서](step2.3-runbook.md)에 있다. 이 문서는 이미지별로 **Dockerfile이 어떻게 바뀌었는지, 그 뜻, 크기 변화**만 모았다.

| 구분 | 이미지 태그 | 커밋 |
|---|---|---|
| 개선 전 | `iot-*:step2.2` | `ba5f729` |
| 개선 후 | `iot-*:step2.3` | `278da36` (Dockerfile 기준, 문서는 그 뒤) |

측정: 작업 환경, 2026-11-17. 크기는 `docker images`의 크기(압축을 푼 크기, 1000 단위).

---

## 0. 한눈에 보기

| 이미지 | step2 (참고) | 개선 전 step2.2 | **개선 후 step2.3** | 줄어든 비율 (step2.2 대비) | Docker Hub에 올라가는 크기 (압축) |
|---|---|---|---|---|---|
| iot-dashboard-api | 1.79GB | 1.73GB | **184MB** | -89% (약 1/9) | 477MB(step2) → **49MB** |
| iot-sensor-worker | 1.72GB | 1.68GB | **136MB** | -92% (약 1/12) | 454MB(step2) → **37MB** |
| iot-web | 1.79GB | 1.73GB | **19.8MB** | -99% (약 1/87) | 466MB(step2) → **5.5MB** |
| **합계** | 5.30GB | 5.14GB | **340MB** | **-93%** | 1.40GB → **92MB** |

세 이미지에 공통으로 쓴 방법:

| 방법 | 하는 일 | 비유 |
|---|---|---|
| **바탕 이미지 선택** | `FROM`을 Debian 전체판(컴파일러 · 개발 도구 포함, 약 1.6GB)에서 **기능이 그대로 돌아가는 것 중 가장 작은 판**으로 바꾼다 | 집을 지을 때 공장 전체가 아니라 필요한 땅만 산다 |
| **멀티 스테이지** | Dockerfile을 **두 단계**로 나눈다. 1단계(작업대)에서 설치 · 빌드하고, 2단계(최종 이미지)에는 **결과물만 복사**한다. 1단계는 최종 이미지에 남지 않는다 | 가구를 공방에서 조립하고 트럭에는 **가구만** 싣는다 (공구함은 공방에 둔다) |
| `.dockerignore` 넓힘 | 테스트 · 문서 · 개발용 목록 · Dockerfile을 빌드 재료에서 뺀다 | 크기 차이는 KB 단위. 이미지 안에서 쓸모없는 파일이 빠진다 |

바탕 이미지는 후보를 모두 받아 **같은 Dockerfile에서 `FROM`만 바꿔** 직접 만들어 비교한 뒤 골랐다 ([안내서 4장](step2.3-runbook.md#4-바탕-이미지-비교)).

바뀌지 않은 것: 하는 일 · 화면 · 주소(`localhost:8080`), step2.1의 비루트 실행, step2.2의 명령 순서 · 빌드 캐시. 확인 결과: 3개 모두 healthy, 자동 검증 16/16.

---

## 1. iot-dashboard-api

### 1.1 Dockerfile 변화 (주석 뺌)

**개선 전 (step2.2)** — 한 단계

```dockerfile
FROM python:3.12
WORKDIR /app
ENV PYTHONUNBUFFERED=1
EXPOSE 8000
RUN useradd --uid 10001 --user-group --create-home --shell /usr/sbin/nologin app
COPY services/dashboard-api/requirements.txt /app/requirements.txt
RUN --mount=type=cache,target=/root/.cache/pip \
    pip install -r requirements.txt
COPY services/dashboard-api/ /app/
USER 10001
HEALTHCHECK ... CMD python -c "... urlopen('http://localhost:8000/healthz' ...)"
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]
```

**개선 후 (step2.3)** — 두 단계

```dockerfile
# ---- 1단계: build (부품 설치 작업대, 최종 이미지에 안 들어감)
FROM python:3.12-alpine AS build
RUN python -m venv --without-pip /opt/venv
COPY services/dashboard-api/requirements.txt /tmp/requirements.txt
RUN --mount=type=cache,target=/root/.cache/pip \
    pip --python /opt/venv/bin/python install -r /tmp/requirements.txt

# ---- 2단계: 실행 (최종 이미지)
FROM python:3.12-alpine
WORKDIR /app
ENV PATH=/opt/venv/bin:$PATH \
    PYTHONUNBUFFERED=1
EXPOSE 8000
RUN adduser -D -u 10001 -s /sbin/nologin app
COPY --from=build /opt/venv /opt/venv
COPY services/dashboard-api/ /app/
USER 10001
HEALTHCHECK ... CMD python -c "... urlopen('http://localhost:8000/healthz' ...)"
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]
```

### 1.2 바뀐 줄과 의미

| 바뀐 곳 | 개선 전 → 개선 후 | 의미 |
|---|---|---|
| 바탕 이미지 | `FROM python:3.12` → `FROM python:3.12-alpine` (두 단계 모두) | Debian 전체판(1.62GB, gcc · git 등 개발 도구 포함) 대신 **Alpine 리눅스 + Python**(74.8MB). 실행에 필요 없는 도구가 통째로 빠진다 |
| 단계 나누기 | 한 단계 → `FROM ... AS build` + `FROM ...` | 1단계 `build`는 **설치만 하는 작업대**. 최종 이미지에는 2단계만 남는다 |
| 부품 설치 위치 | `pip install` (시스템 폴더에) → `python -m venv --without-pip /opt/venv` + `pip --python /opt/venv/bin/python install` | 부품을 **`/opt/venv` 한 폴더에 모아** 설치한다. 그래야 2단계로 한 줄에 옮길 수 있다. `--without-pip`: 실행에 필요 없는 pip를 가상환경에 넣지 않는다 |
| 부품 목록 복사 | `/app/requirements.txt` → `/tmp/requirements.txt` (1단계에만) | 부품 목록은 설치할 때만 필요 → 최종 이미지 밖 |
| 부품 가져오기 | (없음) → `COPY --from=build /opt/venv /opt/venv` | **1단계에서 설치한 결과(가상환경 폴더)만** 최종 이미지로 복사. pip 실행 흔적 · 설치 도구는 따라오지 않는다 |
| 실행 경로 | (없음) → `ENV PATH=/opt/venv/bin:$PATH` | `uvicorn` · `python`이 가상환경 안의 것을 먼저 찾게 한다 |
| 사용자 만들기 | `useradd --uid 10001 ...` → `adduser -D -u 10001 ...` | Alpine에는 `useradd`가 없다. 같은 일(UID 10001, 비밀번호 없는 `app` 사용자)을 Alpine 명령으로 |
| 그대로 | `USER 10001`, `HEALTHCHECK`, `CMD`, 포트 8000 | step2.1 비루트 · 동작 방식 그대로 |

**왜 alpine인가** (같은 Dockerfile에서 `FROM`만 바꿔 만든 크기):

| 바탕 이미지 | 바탕 크기 | 만든 dashboard-api 크기 | 결과 |
|---|---|---|---|
| `python:3.12` | 1.62GB | 1.72GB | 동작함, 너무 큼 |
| `python:3.12-slim` | 179MB | 291MB | 동작함 |
| **`python:3.12-alpine`** | **74.8MB** | **184MB** | **동작함 (healthy · 자동 검증 16/16), 가장 작음 → 고름** |
| `gcr.io/distroless/python3-debian12` | 80.3MB | (안 만듦) | 바탕부터 alpine보다 크고 Python 3.11, 셸 없음 |
| `cgr.dev/chainguard/python:latest` | 106MB | (안 만듦) | 바탕부터 크고 무료판은 `latest`만 있어 버전 고정 불가 |

FastAPI · uvicorn 등 부품이 모두 Alpine용으로 미리 컴파일된 파일(`musllinux` wheel)을 제공해 컴파일러 없이 설치된다.

### 1.3 크기 변화

| 단계 | 크기 | 무엇이 빠졌나 |
|---|---|---|
| 개선 전 step2.2 | 1.73GB | (바탕 1.62GB + 설치한 부품 층 92.2MB + 코드) |
| 바탕 alpine | 197MB | Debian 전체판의 개발 도구 · 라이브러리 |
| + 멀티 스테이지 | 184MB | 설치 과정의 흔적 · pip (부품 층 92.2MB → `/opt/venv` 78.2MB) |
| + `.dockerignore` | 184MB (-33kB) | 이미지 안의 `tests`, `pytest.ini`, `requirements-dev.txt`, `README.md`, `Dockerfile` |
| **개선 후 step2.3** | **184MB** | **-89%** (압축 49MB) |

---

## 2. iot-sensor-worker

### 2.1 Dockerfile 변화 (주석 뺌)

**개선 전 (step2.2)** — 한 단계

```dockerfile
FROM python:3.12
WORKDIR /app
ENV SCHEMA_PATH=/app/schema/telemetry.v1.json \
    WORKER_HTTP_PORT=8081 \
    PYTHONUNBUFFERED=1
EXPOSE 8081
RUN useradd --uid 10001 --user-group --create-home --shell /usr/sbin/nologin app
COPY services/sensor-worker/requirements.txt /app/requirements.txt
RUN --mount=type=cache,target=/root/.cache/pip \
    pip install -r requirements.txt
COPY schema/ /app/schema/
COPY services/sensor-worker/ /app/
USER 10001
HEALTHCHECK ... CMD python -c "... urlopen('http://localhost:%s/healthz' % WORKER_HTTP_PORT ...)"
CMD ["python", "-m", "app.main"]
```

**개선 후 (step2.3)** — 두 단계

```dockerfile
# ---- 1단계: build (부품 설치 작업대, 최종 이미지에 안 들어감)
FROM python:3.12-alpine AS build
RUN python -m venv --without-pip /opt/venv
COPY services/sensor-worker/requirements.txt /tmp/requirements.txt
RUN --mount=type=cache,target=/root/.cache/pip \
    pip --python /opt/venv/bin/python install -r /tmp/requirements.txt

# ---- 2단계: 실행 (최종 이미지)
FROM python:3.12-alpine
WORKDIR /app
ENV PATH=/opt/venv/bin:$PATH \
    SCHEMA_PATH=/app/schema/telemetry.v1.json \
    WORKER_HTTP_PORT=8081 \
    PYTHONUNBUFFERED=1
EXPOSE 8081
RUN adduser -D -u 10001 -s /sbin/nologin app
COPY --from=build /opt/venv /opt/venv
COPY schema/ /app/schema/
COPY services/sensor-worker/ /app/
USER 10001
HEALTHCHECK ... CMD python -c "... urlopen('http://localhost:%s/healthz' % WORKER_HTTP_PORT ...)"
CMD ["python", "-m", "app.main"]
```

### 2.2 바뀐 줄과 의미

dashboard-api와 **같은 방식**이다 ([1.2](#12-바뀐-줄과-의미) 표의 설명이 그대로 적용됨).

| 바뀐 곳 | 개선 전 → 개선 후 | 의미 |
|---|---|---|
| 바탕 이미지 | `python:3.12` → `python:3.12-alpine` (두 단계 모두) | 1.62GB → 74.8MB. 개발 도구가 빠진 작은 리눅스 |
| 단계 나누기 | 한 단계 → `AS build` + 실행 단계 | 설치는 1단계에서, 최종 이미지는 2단계만 |
| 부품 설치 | `pip install` → `/opt/venv`에 `pip --python ...` | 설치 결과를 한 폴더에 모음 |
| 부품 가져오기 | (없음) → `COPY --from=build /opt/venv /opt/venv` | 설치 결과만 복사 |
| 실행 경로 | `ENV`에 `PATH=/opt/venv/bin:$PATH` 추가 | `python -m app.main`이 가상환경의 부품을 쓴다 |
| 사용자 만들기 | `useradd` → `adduser -D -u 10001` | Alpine 명령으로 같은 사용자 |
| 그대로 | 스키마 복사(`COPY schema/`), 환경 변수, `USER 10001`, `HEALTHCHECK`, `CMD`, 포트 8081 | 동작 방식 그대로 |

**바탕 이미지 비교** (같은 Dockerfile에서 `FROM`만 바꿔 만든 크기): `python:3.12` 1.66GB / `-slim` 239MB / **`-alpine` 136MB (고름)**. distroless · chainguard는 1.2와 같은 이유로 제외.

### 2.3 크기 변화

| 단계 | 크기 | 무엇이 빠졌나 |
|---|---|---|
| 개선 전 step2.2 | 1.68GB | (바탕 1.62GB + 설치한 부품 층 51.5MB + 스키마 · 코드) |
| 바탕 alpine | 149MB | Debian 전체판의 개발 도구 · 라이브러리 |
| + 멀티 스테이지 | 136MB | 설치 과정의 흔적 · pip (부품 층 51.5MB → `/opt/venv` 42.4MB) |
| + `.dockerignore` | 136MB (-70kB) | 이미지 안의 `tests`, `pytest.ini`, `requirements-dev.txt`, `README.md`, `Dockerfile`, `schema/examples` |
| **개선 후 step2.3** | **136MB** | **-92%** (압축 37MB) |

> Python 이미지 2개는 **바탕 이미지 선택이 대부분**을 줄였다. 멀티 스테이지는 13MB씩이다. 부품이 미리 컴파일된 파일로 와서 1단계에만 두고 버릴 컴파일 도구가 없기 때문이다. 나중에 컴파일이 필요한 부품이 생기면 그 도구는 1단계에만 남으므로, 멀티 스테이지 구조가 그때 크기를 지켜 준다.

---

## 3. iot-web

### 3.1 Dockerfile 변화 (주석 뺌)

**개선 전 (step2.2)** — 한 단계, 화면을 **만드는 도구(node)로 그대로 서빙**

```dockerfile
FROM node:22
WORKDIR /app
ENV API_URL=http://dashboard-api:8000
EXPOSE 8080
COPY services/web/package.json services/web/package-lock.json /app/
RUN --mount=type=cache,target=/root/.npm \
    npm ci
RUN mkdir -p /app/node_modules/.vite-temp && chown 1000:1000 /app/node_modules/.vite-temp
COPY services/web/ /app/
RUN npm run build
HEALTHCHECK ... CMD node -e "fetch('http://localhost:8080/')..."
USER 1000
CMD ["npx", "vite", "preview", "--host", "0.0.0.0", "--port", "8080", "--strictPort"]
```

**개선 후 (step2.3)** — 두 단계, node로 **만들고** nginx로 **서빙**

```dockerfile
# ---- 1단계: build (화면 파일을 만드는 작업대, node · node_modules는 최종 이미지에 안 들어감)
FROM node:22-alpine AS build
WORKDIR /app
COPY services/web/package.json services/web/package-lock.json /app/
RUN --mount=type=cache,target=/root/.npm \
    npm ci
COPY services/web/ /app/
RUN npm run build

# ---- 2단계: 실행 (최종 이미지: nginx + 화면 파일)
FROM nginxinc/nginx-unprivileged:1.27-alpine-slim
COPY services/web/nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /app/dist /usr/share/nginx/html
EXPOSE 8080
HEALTHCHECK ... CMD wget -q -O /dev/null http://127.0.0.1:8080/ || exit 1
USER 101
```

`services/web/nginx.conf`도 `listen 80` → `listen 8080`으로 고쳤다 (비루트는 1024 아래 포트를 못 연다).

### 3.2 바뀐 줄과 의미

| 바뀐 곳 | 개선 전 → 개선 후 | 의미 |
|---|---|---|
| 1단계 바탕 | `FROM node:22` → `FROM node:22-alpine AS build` | 화면 파일을 **만드는 데만** 쓰는 작업대. 이 단계는 최종 이미지에 안 들어가므로 무엇을 써도 최종 크기는 같다(19.8MB). 빌드할 때 받는 양이 가장 적은 alpine(239MB, Debian판 1.64GB)을 고름 |
| 2단계 바탕 (서버) | (없음, node가 서빙) → `FROM nginxinc/nginx-unprivileged:1.27-alpine-slim` | 개발용 서버(Vite 미리보기) 대신 **운영용 웹 서버 nginx**. 비루트판이라 처음부터 UID 101로 돌고 8080을 연다. `-alpine-slim`은 nginx 본체만 든 가장 작은 판(19.5MB) |
| 화면 파일 가져오기 | (없음) → `COPY --from=build /app/dist /usr/share/nginx/html` | `npm run build`가 만든 **결과물(html · js · css, 279kB)만** 복사. node · `node_modules`(79MB) · 소스는 1단계에 남는다 |
| `/api` 넘기기 | `ENV API_URL=...` (Vite proxy) → `COPY services/web/nginx.conf ...` | 화면이 부르는 `/api/...`를 nginx가 `dashboard-api:8000`으로 넘긴다 |
| 쓰기 폴더 | `RUN mkdir -p .../.vite-temp && chown ...` → 삭제 | Vite 미리보기가 쓰던 폴더라 nginx에는 필요 없음 |
| 상태 확인 | `node -e "fetch(...)"` → `wget -q -O /dev/null http://127.0.0.1:8080/` | 최종 이미지에 node가 없다. Alpine 기본 도구 `wget`으로 첫 화면을 받아 본다 |
| 실행 사용자 | `USER 1000`(node) → `USER 101`(nginx) | 여전히 root 아님. 숫자로 적어 Kubernetes `runAsNonRoot`도 통과 |
| 실행 명령 | `CMD npx vite preview ...` → (바탕 이미지의 nginx 실행 명령) | 서버가 바뀜 |

**왜 alpine-slim인가** (같은 Dockerfile에서 2단계 `FROM`만 바꿔 만든 크기):

| 2단계 바탕 이미지 | 바탕 크기 | 만든 web 크기 | 결과 |
|---|---|---|---|
| `nginxinc/nginx-unprivileged:1.27` (Debian) | 279MB | 280MB | `wget`이 없어 HEALTHCHECK 실패 → `curl`로 바꿔야 함 |
| `nginxinc/nginx-unprivileged:1.27-alpine` | 73.7MB | 74MB | 동작함. 쓰지 않는 추가 모듈(njs · 이미지 필터 · geoip · xslt) 포함 |
| **`nginxinc/nginx-unprivileged:1.27-alpine-slim`** | **19.5MB** | **19.8MB** | **동작함 (healthy · 화면 · `/api` 200 · 자동 검증 16/16), 가장 작음 → 고름.** 우리 `nginx.conf`는 기본 기능(정적 파일 · `proxy_pass`)만 쓴다 |

### 3.3 크기 변화

| 단계 | 크기 | 무엇이 빠졌나 |
|---|---|---|
| 개선 전 step2.2 | 1.73GB | (node:22 1.64GB + `node_modules` 79.2MB + 빌드 결과 1.2MB + 소스) |
| 바탕 alpine (node:22-alpine, 아직 한 단계) | 349MB | Debian 전체판의 개발 도구 · 라이브러리 |
| + 멀티 스테이지 (2단계 nginx alpine) | 74MB | node 자체 · `node_modules` · 소스 · Vite |
| + `.dockerignore` | 74MB | (빌드 재료만 줄고 최종 이미지는 그대로) |
| + 2단계 바탕 alpine-slim | 19.8MB | nginx 추가 모듈 · 부가 도구 |
| **개선 후 step2.3** | **19.8MB** | **-99%** (압축 5.5MB) |

> web은 **멀티 스테이지가 가장 크게** 줄였다. 화면은 한 번 만들면 html · js · css 파일(279kB)일 뿐이라, 만드는 도구(node, 약 240MB 이상)를 실행 이미지에 둘 이유가 없다.

---

## 4. 정리

| 이미지 | 개선 전 → 개선 후 | 가장 크게 줄인 방법 | 최종 바탕 이미지 |
|---|---|---|---|
| iot-dashboard-api | 1.73GB → **184MB** (-89%) | 바탕 이미지 선택 (1.73GB → 197MB) | `python:3.12-alpine` |
| iot-sensor-worker | 1.68GB → **136MB** (-92%) | 바탕 이미지 선택 (1.68GB → 149MB) | `python:3.12-alpine` |
| iot-web | 1.73GB → **19.8MB** (-99%) | 멀티 스테이지 (349MB → 74MB) + 바탕 선택 | 1단계 `node:22-alpine`, 최종 `nginx-unprivileged:1.27-alpine-slim` |

- 3개 합계 5.14GB → 340MB (-93%), Docker Hub에 올라가는 크기(압축) 합계 92MB. Kubernetes(step3 · 4)에서 새 노드에 Pod를 띄울 때 받는 양이 그만큼 줄어 더 빨리 뜬다.
- 처음 빌드 시간(3개 합계)도 62.3초 → 34.1초로 줄었다. step2.2의 "소스만 고치면 1 ~ 2초 재빌드"는 그대로다.
- 바탕 기준은 "**기능 · 코드가 그대로 돌아가는 것 중 가장 작은 것**". 후보 11개를 받아 같은 Dockerfile로 직접 만들어 비교했다 ([안내서 4장](step2.3-runbook.md#4-바탕-이미지-비교)).
- 주의: Alpine은 C 라이브러리(musl)가 Debian과 달라, 나중에 Alpine용 파일이 없는 부품을 추가하면 1단계에 컴파일 도구를 넣거나 `-slim`으로 바꾼다. nginx 추가 모듈(njs 등)이 필요해지면 `-alpine-slim` → `-alpine`.
