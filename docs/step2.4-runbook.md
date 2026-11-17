# step2.4 따라 하기: Compose로 APP · DB 함께 실행

step2 ~ 2.3에서는 컨테이너 10개를 `docker run` 명령 여러 개(스크립트 `docker/up.sh` · `down.sh`)로 하나씩 띄우고 지웠다. step2.4에서는 레포 맨 위의 **`compose.yaml` 파일 하나**에 "무엇을 어떤 순서로 띄울지"를 적어 두고, **명령 한 줄**로 전체를 띄우고 한 줄로 지운다.

하는 일과 화면은 그대로다. 앱 이미지의 Dockerfile도 바꾸지 않는다 (내용은 step2.3과 같고 태그만 `step2.4`).

| 컨테이너 | 이미지 (로컬 / Docker Hub) | 만드는 곳 |
|---|---|---|
| sensor-worker | `iot-sensor-worker:step2.4` / `goungbast251/iot-sensor-worker:step2.4` | `compose.yaml`의 `build` (Dockerfile은 step2.3 그대로) |
| dashboard-api | `iot-dashboard-api:step2.4` / `goungbast251/iot-dashboard-api:step2.4` | 위와 같음 |
| web | `iot-web:step2.4` / `goungbast251/iot-web:step2.4` | 위와 같음 |
| init · bridge | `iot-local:step2` / `goungbast251/iot-local:step2` | step2 이미지 그대로 (11/17 결정) |
| simulator | `iot-simulator:step2` / `goungbast251/iot-simulator:step2` | step2 이미지 그대로 |
| mosquitto · dynamodb · elasticmq · moto | 공개 이미지 4개 (step2와 같은 버전) | 받기만 함 |

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. 고쳐 쓸 곳은 없다.
- 상자마다 **"이렇게 보이면 성공"** 출력이 있다. 내 화면과 같으면 다음으로 넘어간다.
- 다르면 그 자리에서 멈추고 [14. 문제 해결](#14-문제-해결)에서 같은 증상을 찾는다.

> 출력은 2026-11-17에 이 문서의 명령을 그대로 실행해 받은 **실제 결과**다 (Docker 29.9 · Compose 5.7).
> 시간(초), 컨테이너 ID, 커밋 번호는 내 화면과 다를 수 있다. **모양과 굵은 글자**가 같으면 성공이다.
> 이 안내서에는 아직 화면 그림이 없다. 출력 글자를 그대로 옮겼다.
> 컨테이너별 변화 · 의미만 짧게 보려면 [step2.4 요약](step2.4-summary.md).
> [step2.3 안내서](step2.3-runbook.md)를 끝까지 해 봤다고 생각하고 쓴 문서다. 터미널 2개(T1 · T2), 레포 위치 `~/iot-cloud/iot-app`도 같다.

---

## 목차

- [0. 시작 전에](#0-시작-전에)
- [1. 왜 하나](#1-왜-하나)
- [2. 무엇이 바뀌었나](#2-무엇이-바뀌었나)
- [3. compose.yaml 한 줄씩 읽기](#3-composeyaml-한-줄씩-읽기)
- [4. 코드 받기](#4-코드-받기)
- [5. 한 줄로 만들고 띄우기](#5-한-줄로-만들고-띄우기)
- [6. 상태 보기 (ps)](#6-상태-보기-ps)
- [7. 로그 보기 (logs)](#7-로그-보기-logs)
- [8. 실행 사용자 · /api 확인](#8-실행-사용자--api-확인)
- [9. 화면 확인 (시뮬레이터)](#9-화면-확인-시뮬레이터)
- [10. 자동 검증 (시나리오 16개)](#10-자동-검증-시나리오-16개)
- [11. Docker Hub에 올리기 · 받은 이미지로 띄우기](#11-docker-hub에-올리기--받은-이미지로-띄우기)
- [12. 끄기 · 정리](#12-끄기--정리)
- [13. step2 방식과 비교](#13-step2-방식과-비교)
- [14. 문제 해결](#14-문제-해결)
- [15. 결과 요약](#15-결과-요약)

---

## 0. 시작 전에

### 0.1 필요한 것

| 항목 | 확인 명령 | 이렇게 나오면 됨 |
|---|---|---|
| step2 도구 이미지 2개 | `docker images \| grep -E 'iot-(local\|simulator):step2 '` | `iot-local` · `iot-simulator` 2줄 |
| Docker Compose v2.20 이상 | `docker compose version --short` | `2.20` 이상 숫자 (Docker Desktop · 최근 Docker Engine에는 들어 있다) |
| Docker Hub 로그인 (11장에서만) | `docker login` | `Login Succeeded` |

step2 도구 이미지가 없으면 [step2 안내서 1장](step2-runbook.md)으로 먼저 만든다.

> `docker-compose`(가운데 `-`)는 예전 v1 명령이다. 이 안내서는 **`docker compose`(띄어쓰기)** 만 쓴다.

### 0.2 앞 단계 컨테이너 끄기

step2.3에서 `up.sh`로 띄운 컨테이너가 남아 있으면 포트(1883 · 8000 · 8080 · 8081)가 겹친다. **T1**에서 먼저 끈다:

```bash
cd ~/iot-cloud/iot-app
bash docker/down.sh
```

**이렇게 보이면 성공**: 마지막 줄 `모두 지움`.

### 0.3 이번에 쓰는 변수

`compose.yaml`은 `up.sh`와 **같은 이름의 변수**를 읽는다. 적지 않으면 기본값을 쓴다.

| 변수 | 기본값 | 바꾸는 것 |
|---|---|---|
| `IMAGE_PREFIX` | (비어 있음 = 내 컴퓨터 이미지) | 이미지 이름 앞부분. `goungbast251/`이면 Docker Hub 이미지 |
| `IMAGE_TAG` | `step2.4` | 앱 3개(sensor-worker · dashboard-api · web)의 태그 |
| `TOOLS_TAG` | `step2` | 도구 이미지(`iot-local` · `iot-simulator`)의 태그 |

---

## 1. 왜 하나

step2.3까지 컨테이너를 띄우는 방법은 `docker/up.sh` 안의 **명령 11개**였다.

```bash
docker network create iot-net
docker run -d --name mosquitto --network iot-net -p 1883:1883 eclipse-mosquitto:2.0.20 mosquitto -c /mosquitto-no-auth.conf
docker run -d --name dynamodb  --network iot-net amazon/dynamodb-local:2.5.4 -jar DynamoDBLocal.jar -inMemory -sharedDb
# ... (공개 이미지 2개 더, tools, 초기화 반복, 앱 4개)
```

이 방식의 불편한 점:

| 불편한 점 | 예 |
|---|---|
| **순서를 사람이 맞춘다** | 초기화(큐 · 테이블 만들기)가 끝나기 전에 sensor-worker가 뜨면 큐를 못 찾는다 → `sleep 3`과 30번 반복 루프를 직접 썼다 |
| **설정이 명령 속에 흩어져 있다** | 포트 · 환경 파일 · 네트워크가 `docker run` 줄마다 반복된다. web 포트 하나 바꾸려면 `up.sh`의 해당 줄을 찾아야 한다 |
| **끄는 명령을 따로 관리한다** | `down.sh`에 컨테이너 이름 10개를 다시 적었다. 하나를 추가하면 두 파일을 고쳐야 한다 |
| **상태 · 로그를 하나씩 본다** | `docker logs sensor-worker`, `docker logs bridge` ... |

Compose는 "**무엇이 있어야 하는지**"를 파일(`compose.yaml`)에 적으면, 그 상태를 만드는 순서와 명령은 Compose가 알아서 정한다.

| 하고 싶은 것 | step2 ~ 2.3 | step2.4 |
|---|---|---|
| 전부 띄우기 | `bash docker/up.sh` (안에 명령 11개 + 반복 루프) | `docker compose up -d --build --wait` |
| 상태 보기 | `docker ps --format ...` | `docker compose ps` |
| 로그 보기 | 컨테이너마다 `docker logs <이름>` | `docker compose logs` |
| 시뮬레이터 | `docker run -it --rm --name simulator --network iot-net --env-file docker/env.docker iot-simulator:step2` | `docker compose run --rm simulator` |
| 전부 지우기 | `bash docker/down.sh` (안에 이름 10개) | `docker compose down` |

비유: step2는 손님이 올 때마다 "의자 놓고, 컵 놓고, 물 끓이고..."를 **말로 하나하나 시키는 것**이고, Compose는 **배치도 한 장**을 주면 그대로 차려 주는 것이다.

> Kubernetes(step3 · 4)도 같은 생각이다. "Pod 3개가 있어야 한다"를 YAML로 적으면 Kubernetes가 그 상태를 만든다. `compose.yaml`은 그 연습이다.

---

## 2. 무엇이 바뀌었나

| 파일 | 바뀐 것 |
|---|---|
| `compose.yaml` (새로, 레포 맨 위) | 서비스 10개(공개 이미지 4 + 초기화 1 + 앱 4 + 시뮬레이터 1)의 이미지 · 설정 · 포트 · 순서 |
| `docs/step2.4-runbook.md` (새로) | 이 안내서 |

바꾸지 않은 것:

- **Dockerfile 3개 · `.dockerignore`**: step2.3 그대로. 그래서 `step2.4` 이미지는 내용이 step2.3과 같다 (크기 136 · 184 · 19.8MB).
- **`docker/env.docker`**: 그대로 `env_file`로 읽는다. 컨테이너끼리 찾는 주소(`mosquitto` · `dynamodb` · `elasticmq` · `moto` · `dashboard-api`)도 그대로다. Compose는 **서비스 이름**을 주소로 쓰므로 서비스 이름을 step2 컨테이너 이름과 똑같이 지었다.
- **`docker/up.sh` · `down.sh` · `build.sh` · `push.sh`**: 남겨 둔다 (앞 단계 안내서를 다시 해 볼 때 씀).

달라지는 이름:

| | step2 ~ 2.3 (`up.sh`) | step2.4 (Compose) |
|---|---|---|
| 컨테이너 이름 | `sensor-worker` | `iot-sensor-worker-1` (`<프로젝트 이름>-<서비스 이름>-<번호>`) |
| 네트워크 | `iot-net` | `iot_default` (Compose가 만들고 지움) |
| 초기화 | `tools` 컨테이너 + `docker exec tools python local/init_aws.py` | `init` 서비스 (한 번 돌고 `Exited (0)`) |
| 명령에서 부르는 이름 | `docker exec sensor-worker ...` | `docker compose exec sensor-worker ...` (서비스 이름) |

---

## 3. compose.yaml 한 줄씩 읽기

레포 맨 위의 `compose.yaml` 전문이다. 주석(`#`)이 줄마다 역할을 설명한다.

```yaml
# 프로젝트 이름: 컨테이너 이름(iot-web-1 ...)과 네트워크 이름(iot_default) 앞에 붙는다
name: iot

# 여러 서비스가 함께 쓰는 설정을 한 번만 적고 아래에서 <<: *이름 으로 가져다 쓴다 (YAML 앵커)
x-app-env: &app-env
  # step2와 같은 공통 환경 변수 파일 (docker run --env-file docker/env.docker 대신)
  env_file: docker/env.docker

services:
  # ---------- 1) AWS · IoT Core 대신 쓰는 공개 이미지 4개 (DB · 큐 · 알림 · MQTT) ----------
  mosquitto:
    image: eclipse-mosquitto:2.0.20
    command: mosquitto -c /mosquitto-no-auth.conf
    ports:
      - "1883:1883"

  dynamodb:
    image: amazon/dynamodb-local:2.5.4
    command: -jar DynamoDBLocal.jar -inMemory -sharedDb

  elasticmq:
    image: softwaremill/elasticmq-native:1.6.11
    command: -Dnode-address.host=elasticmq

  moto:
    image: motoserver/moto:5.1.4

  # ---------- 2) 초기화: 큐 · 토픽 · 테이블을 만들고 끝나는 1회 서비스 ----------
  init:
    <<: *app-env
    image: ${IMAGE_PREFIX:-}iot-local:${TOOLS_TAG:-step2}
    command:
      - sh
      - -c
      - |
        for i in $$(seq 1 30); do
          if out=$$(python local/init_aws.py 2>&1); then echo "$$out"; exit 0; fi
          echo "아직 준비 중... ($$i)"; sleep 2
        done
        echo "$$out"; exit 1
    depends_on: [mosquitto, dynamodb, elasticmq, moto]
    restart: "no"

  # ---------- 3) 앱 ----------
  bridge:
    <<: *app-env
    image: ${IMAGE_PREFIX:-}iot-local:${TOOLS_TAG:-step2}
    depends_on:
      init:
        condition: service_completed_successfully
    restart: unless-stopped

  sensor-worker:
    <<: *app-env
    image: ${IMAGE_PREFIX:-}iot-sensor-worker:${IMAGE_TAG:-step2.4}
    build:
      context: .
      dockerfile: services/sensor-worker/Dockerfile
    ports:
      - "8081:8081"
    depends_on:
      init:
        condition: service_completed_successfully
    restart: unless-stopped

  dashboard-api:
    # (sensor-worker와 같은 모양. 포트 8000, Dockerfile services/dashboard-api/Dockerfile)

  web:
    image: ${IMAGE_PREFIX:-}iot-web:${IMAGE_TAG:-step2.4}
    build:
      context: .
      dockerfile: services/web/Dockerfile
    ports:
      - "8080:8080"
    depends_on:
      dashboard-api:
        condition: service_healthy
    restart: unless-stopped

  # ---------- 4) 시뮬레이터: 평소에는 안 뜨고, 필요할 때 docker compose run 으로 ----------
  simulator:
    <<: *app-env
    image: ${IMAGE_PREFIX:-}iot-simulator:${TOOLS_TAG:-step2}
    profiles: [sim]
    stdin_open: true
    tty: true
    depends_on: [mosquitto, dashboard-api]
```

> 위는 읽기 쉽게 주석 일부와 dashboard-api 본문을 줄였다. 실제 파일은 `cat compose.yaml`로 본다.

### 3.1 `docker run` 옵션이 어디로 갔나

| `up.sh`의 `docker run` | `compose.yaml` | 뜻 |
|---|---|---|
| `--name sensor-worker` | 서비스 이름 `sensor-worker:` | 다른 컨테이너가 이 이름으로 찾는다 |
| `--network iot-net` | (적지 않음) | Compose가 프로젝트마다 네트워크 `iot_default`를 만들어 모든 서비스를 넣는다 |
| `--env-file docker/env.docker` | `env_file: docker/env.docker` (앵커 `*app-env`로 5곳에서 같이 씀) | 공통 환경 변수 |
| `-p 8081:8081` | `ports: ["8081:8081"]` | 내 컴퓨터 포트 : 컨테이너 포트 |
| `-d` | `docker compose up -d` | 뒤에서 실행 |
| 이미지 뒤의 명령 (`mosquitto -c ...`) | `command:` | 이미지의 기본 명령 대신 실행 |
| `iot-sensor-worker:$T` (`IMAGE_PREFIX` · `IMAGE_TAG`) | `image: ${IMAGE_PREFIX:-}iot-sensor-worker:${IMAGE_TAG:-step2.4}` | `${변수:-기본값}`: 변수가 없으면 기본값 |
| `docker build -f ... -t ...` (`build.sh`) | `build: {context: ., dockerfile: ...}` | `--build`를 붙이면 Compose가 빌드해 `image:` 이름을 붙인다 |
| `sleep 3` + 30번 반복 + 순서대로 적기 | `depends_on:` + `condition:` | 순서는 Compose가 지킨다 |
| `-it --rm` (시뮬레이터) | `stdin_open` · `tty` + `docker compose run --rm` | 키보드 입력을 받는 컨테이너 |

### 3.2 순서 정하기: `depends_on`

```
mosquitto ─┐
dynamodb  ─┤
elasticmq ─┼─(켜짐)─▶ init ─(종료 코드 0)─▶ bridge
moto      ─┘                              ├▶ sensor-worker
                                          └▶ dashboard-api ─(healthy)─▶ web
```

| 조건 | 뜻 | 어디에 |
|---|---|---|
| (목록만 적음) = `service_started` | 상대가 **켜지기만** 하면 출발 | init → 공개 이미지 4개 |
| `service_completed_successfully` | 상대가 **끝나고 종료 코드가 0**이어야 출발. 실패(1)하면 출발하지 않고 `up`이 오류로 끝난다 | bridge · sensor-worker · dashboard-api → init |
| `service_healthy` | 상대의 HEALTHCHECK가 **healthy**여야 출발 | web → dashboard-api |

> 공개 이미지 4개에는 HEALTHCHECK가 없어서 "켜졌다"와 "요청을 받을 수 있다" 사이에 몇 초 차이가 있다. 그래서 init 안에 **다시 하기**(2초 간격, 최대 30번)를 남겨 두었다. `up.sh`의 반복 루프를 그대로 옮긴 것이다.
> `$$`는 Compose 변수(`${...}`)가 아니라 **셸의 `$`** 라는 뜻이다. `$`를 하나만 쓰면 Compose가 먼저 바꿔 버린다.

### 3.3 그 밖의 줄

| 줄 | 뜻 |
|---|---|
| `restart: unless-stopped` | 앱이 오류로 꺼지면 다시 켠다 (내가 끈 것은 그대로). Kubernetes Deployment가 Pod를 다시 띄우는 것과 비슷 |
| `restart: "no"` (init) | 한 번 하고 끝나는 일이므로 다시 켜지 않는다 |
| `profiles: [sim]` | `up`에 포함하지 않는다. `docker compose run simulator`처럼 **직접 부를 때만** 뜬다 |
| `x-app-env: &app-env` / `<<: *app-env` | `x-`로 시작하는 줄은 Compose가 무시한다. YAML 앵커(`&`)로 이름 붙이고 `<<: *`로 가져다 쓴다 (같은 설정 반복 줄이기) |

---

## 4. 코드 받기

**T1**:

```bash
cd ~/iot-cloud/iot-app
git pull
ls compose.yaml
docker compose config --services
```

**이렇게 보이면 성공**: `compose.yaml`이 있고, 서비스 이름 9개가 나온다 (simulator는 `profiles`라 빠짐). 순서는 다를 수 있다.

```
compose.yaml
dynamodb
elasticmq
moto
mosquitto
init
sensor-worker
dashboard-api
web
bridge
```

> `docker compose config`(뒤에 아무것도 안 붙이면)는 변수를 채우고 앵커를 펼친 **최종 설정**을 보여 준다. 오타가 있으면 여기서 오류가 난다 ([P1](#p1-yaml-line-n-did-not-find-expected-key--services-must-be-a-mapping)).

---

## 5. 한 줄로 만들고 띄우기

```bash
docker compose up -d --build --wait
```

| 붙인 것 | 뜻 |
|---|---|
| `up` | `compose.yaml`대로 만들고 켠다 |
| `-d` | 뒤에서 실행 (터미널을 돌려줌) |
| `--build` | `build:`가 있는 앱 3개를 먼저 빌드 → `iot-*:step2.4` |
| `--wait` | 모든 서비스가 켜지고 HEALTHCHECK가 있는 것은 **healthy가 될 때까지** 기다렸다가 끝난다 (init은 `Exited (0)`이면 통과) |

step2.3에서 같은 Dockerfile로 빌드한 캐시가 있으므로 빌드는 몇 초면 끝난다. 전체 **20 ~ 40초**.

**이렇게 보이면 성공** (앞부분은 빌드 로그, 중간 생략):

```
 Image iot-dashboard-api:step2.4 Building
 Image iot-sensor-worker:step2.4 Building
 Image iot-web:step2.4 Building
 ...
 Image iot-web:step2.4 Built
 Image iot-sensor-worker:step2.4 Built
 Image iot-dashboard-api:step2.4 Built
 Network iot_default Created
 Container iot-mosquitto-1 Created
 ...
 Container iot-init-1 Waiting
 Container iot-init-1 Exited
 Container iot-bridge-1 Started
 Container iot-sensor-worker-1 Started
 Container iot-dashboard-api-1 Started
 Container iot-dashboard-api-1 Waiting
 Container iot-dashboard-api-1 Healthy
 Container iot-web-1 Started
 ...
 Container iot-sensor-worker-1 Healthy
 Container iot-dashboard-api-1 Healthy
 Container iot-web-1 Healthy
```

굵게 볼 곳: **`init-1 Exited` 다음에** bridge · sensor-worker · dashboard-api가 `Started`, **dashboard-api `Healthy` 다음에** web이 `Started`. 3.2의 순서 그대로다. 마지막에 오류 없이 프롬프트로 돌아오면 성공이다.

> HEALTHCHECK가 없는 서비스(공개 이미지 4개 · bridge)도 `Healthy`로 찍힌다. `--wait`는 "켜져 있으면 통과"로 보기 때문이다. 진짜 상태는 6장 `ps`에서 본다.

만든 이미지:

```bash
docker images --format '{{.Repository}}:{{.Tag}}  {{.Size}}' | grep ':step2.4'
```

```
iot-dashboard-api:step2.4  184MB
iot-sensor-worker:step2.4  136MB
iot-web:step2.4  19.8MB
```

크기가 step2.3과 같다 (Dockerfile이 같으므로).

---

## 6. 상태 보기 (ps)

```bash
docker compose ps -a --format 'table {{.Name}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}'
```

`-a`는 끝난 컨테이너(init)도 보여 달라는 뜻이다.

**이렇게 보이면 성공**:

```
NAME                  IMAGE                                  STATUS                      PORTS
iot-bridge-1          iot-local:step2                        Up 14 seconds
iot-dashboard-api-1   iot-dashboard-api:step2.4              Up 14 seconds (healthy)     0.0.0.0:8000->8000/tcp
iot-dynamodb-1        amazon/dynamodb-local:2.5.4            Up 19 seconds               8000/tcp
iot-elasticmq-1       softwaremill/elasticmq-native:1.6.11   Up 19 seconds               9324-9325/tcp
iot-init-1            iot-local:step2                        Exited (0) 14 seconds ago
iot-mosquitto-1       eclipse-mosquitto:2.0.20               Up 19 seconds               0.0.0.0:1883->1883/tcp
iot-moto-1            motoserver/moto:5.1.4                  Up 19 seconds               5000/tcp
iot-sensor-worker-1   iot-sensor-worker:step2.4              Up 14 seconds (healthy)     0.0.0.0:8081->8081/tcp
iot-web-1             iot-web:step2.4                        Up 8 seconds (healthy)      0.0.0.0:8080->8080/tcp
```

- 앱 3개가 **`:step2.4`** 이미지로 **`(healthy)`**
- **init은 `Exited (0)`** = 초기화 성공 후 정상 종료 (꺼져 있는 것이 맞다). `Exited (1)`이면 [P3](#p3-init이-exited-1--bridge-등이-안-뜸)
- web은 `0.0.0.0:8080->8080/tcp`
- 포트가 `8000/tcp`처럼 `->` 없이 적힌 것(dynamodb · elasticmq · moto)은 **네트워크 안에서만** 열려 있다는 뜻이다 (`ports:`를 안 적음)

---

## 7. 로그 보기 (logs)

초기화 결과:

```bash
docker compose logs init
```

**이렇게 보이면 성공** (`아직 준비 중...`은 0 ~ 몇 줄, 공개 이미지가 늦게 준비되면 생김):

```
init-1  | 아직 준비 중... (1)
init-1  | sqs        http://elasticmq:9324
init-1  | sns        http://moto:5000
init-1  | dynamodb   http://dynamodb:8000
init-1  | queue      http://elasticmq:9324/000000000000/iot-ingest-queue  (보관 4일, maxReceiveCount 3)
init-1  | dlq        http://elasticmq:9324/000000000000/iot-ingest-dlq
init-1  | sns topic  arn:aws:sns:ap-northeast-2:123456789012:iot-alert-topic
init-1  | inbox      http://moto:5000/123456789012/iot-alert-inbox  (로컬 전용: 알림 확인용)
init-1  | tables     새로 만듦 6개, 전체 6개
init-1  | thresholds 새로 넣음 3건
```

앱 4개의 마지막 몇 줄을 한꺼번에:

```bash
docker compose logs --tail 3 bridge sensor-worker dashboard-api web
```

**이렇게 보이면 성공** (줄 앞의 `서비스-1 |`로 누가 쓴 줄인지 구분한다. 순서는 섞여 나온다):

```
bridge-1         | ... INFO rule_bridge: 구독 시작: sensors/+/telemetry (브로커 mosquitto:1883) → SQS http://elasticmq:9324/000000000000/iot-ingest-queue
sensor-worker-1  | ... INFO sensor_worker: HTTP :8081 (/healthz, /metrics)
sensor-worker-1  | ... INFO sensor_worker: 시작: 큐 http://elasticmq:9324/000000000000/iot-ingest-queue
dashboard-api-1  | INFO:     Uvicorn running on http://0.0.0.0:8000 (Press CTRL+C to quit)
dashboard-api-1  | INFO:     127.0.0.1:37644 - "GET /healthz HTTP/1.1" 200 OK
web-1            | 127.0.0.1 - - [17/Nov/2026:09:16:27 +0000] "GET / HTTP/1.1" 200 1043 "-" "Wget" "-"
```

> 계속 따라 보려면 `docker compose logs -f`(끝낼 때 `Ctrl + C`, 컨테이너는 안 꺼짐). 하나만 보려면 `docker compose logs -f sensor-worker`.

---

## 8. 실행 사용자 · /api 확인

step2.1 ~ 2.3에서 만든 것이 Compose로 띄워도 그대로인지 본다. `docker compose exec <서비스 이름>`은 `docker exec <컨테이너 이름>`과 같다.

```bash
for s in sensor-worker dashboard-api web; do printf '%-14s %s\n' $s "$(docker compose exec $s id)"; done
curl -s -o /dev/null -w 'web /            %{http_code}\n' http://localhost:8080/
curl -s -o /dev/null -w 'web /api/sensors %{http_code}\n' http://localhost:8080/api/sensors
```

**이렇게 보이면 성공**:

```
sensor-worker  uid=10001(app) gid=10001(app) groups=10001(app)
dashboard-api  uid=10001(app) gid=10001(app) groups=10001(app)
web            uid=101(nginx) gid=101(nginx) groups=101(nginx)
web /            200
web /api/sensors 200
```

- `root`(0)가 없다 (step2.1)
- `/api/sensors`가 **200**: web의 nginx가 `dashboard-api:8000`을 Compose 네트워크 안에서 이름으로 찾았다 (`nginx.conf`의 `resolver 127.0.0.11` = Docker 내부 DNS. Compose 네트워크에서도 같다)

---

## 9. 화면 확인 (시뮬레이터)

**T2**에서 시뮬레이터를 띄운다:

```bash
cd ~/iot-cloud/iot-app
docker compose run --rm simulator
```

| 붙인 것 | 뜻 |
|---|---|
| `run simulator` | `simulator` 서비스 설정(이미지 · `env_file` · 네트워크 · `-it`)으로 컨테이너를 **하나 더** 띄우고, 화면을 이 터미널에 연결 |
| `--rm` | 끝나면 컨테이너를 지운다 |

**이렇게 보이면 성공**: 맨 위에 의존 서비스 확인 줄(`Running` · init `Exited`)이 몇 줄 나온 뒤:

```
... INFO sim.publishers.mqtt: MQTT 연결됨: mosquitto:1883 (TLS=False)
명령:
  set <sensor_id|all> <scenario>   시나리오 전환
  drop <sensor_id|all>             발행 중지 (센서 끊김)
  ...
  quit                             종료
... INFO sim.simulator: 시작: 센서 6개, 주기 5.0초, seq 시작값 ...
```

> `run`은 `depends_on`에 적힌 서비스가 켜져 있는지 확인하고, 그 김에 **init도 한 번 더** 돌린다. init은 여러 번 해도 안전하다 (`tables 새로 만듦 0개, 전체 6개`).

1분쯤 기다린 뒤 브라우저에서 `http://localhost:8080`을 연다. **이렇게 보이면 성공**: 센서 6개 모두 정상, 그래프가 몇 초마다 늘어남. 화면은 step2.3과 같다.

> 예전 화면이 보이거나 비어 있으면 `Ctrl + Shift + R`(강력 새로고침).

확인했으면 **T2**에서 `quit` 입력 후 Enter로 시뮬레이터를 끈다. **꼭 `quit`으로 끈다** (창을 그냥 닫으면 시뮬레이터 컨테이너가 남는다 → [P6](#p6-down에서-network-iot_default-resource-is-still-in-use)).

---

## 10. 자동 검증 (시나리오 16개)

시뮬레이터가 꺼진 상태에서 **T1**:

```bash
docker compose run --rm simulator python -m sim.verify
```

`run` 뒤에 명령을 붙이면 이미지의 기본 명령(시뮬레이터) 대신 그 명령을 실행한다 (step2의 `docker run ... iot-simulator:step2 python -m sim.verify`와 같음). **3분 20초쯤** 걸린다.

**이렇게 보이면 성공** (끝부분):

```
[PASS] TC-13 센서 하나 끊김: 지연 → 응답 없음 → 회복
       멈춘 뒤 20초 stale → 67초 offline → 다시 보내면 online (기대 stale → offline → online)
       (모든 센서 발행을 멈추고 약 70초 기다립니다)
[PASS] TC-14 센서 전부 끊김: 수집 경로 장애
       모두 멈춤 67초 → offline 6개, 수집 경로 장애 True / 다시 보내면 online 6개, 수집 경로 장애 False
[PASS] TC-15 조회 오류 응답
       없는 센서 404 센서 없음: no-such-sensor · minutes=61 422 · hours=73 422 (기대 404 · 422 · 422)
[PASS] TC-16 임계치 조회
       온도 30/33 · 습도 ≤30 ≥70 / ≤20 ≥78 · 전력 6/7 · 연속 3 · 중복 방지 300초 일치

결과: 16개 중 16개 통과
```

마지막 줄 **`결과: 16개 중 16개 통과`**.

---

## 11. Docker Hub에 올리기 · 받은 이미지로 띄우기

step3(EC2 위 Kubernetes)에서 받아 쓸 최종 이미지를 `step2.4` 태그로 올린다. 앱 3개만, `linux/amd64`로 빌드해 올린다 (태그 `step2.4`와 `step2.4-<커밋>` 두 개). 도구 이미지(`iot-local` · `iot-simulator`)는 step2 때 올린 `:step2`를 그대로 쓴다.

```bash
docker login
STAGE=step2.4 IMAGES="sensor-worker dashboard-api web" bash docker/push.sh
```

> `push.sh`의 기본 단계 이름은 아직 `step2.3`이다. 그래서 `STAGE=step2.4`를 앞에 붙인다.

**이렇게 보이면 성공**: 맨 끝에 3줄.

```
== 레지스트리에 올라간 플랫폼 (unknown/unknown은 빌드 기록이라 무시)
goungbast251/iot-sensor-worker:step2.4-xxxxxxx   linux/amd64 ...
goungbast251/iot-dashboard-api:step2.4-xxxxxxx   linux/amd64 ...
goungbast251/iot-web:step2.4-xxxxxxx             linux/amd64 ...
```

올라간 이미지로 띄워 보기 (내 컴퓨터 이미지 대신 Docker Hub에서 받음). `compose.yaml`은 그대로 두고 **변수만** 바꾼다:

```bash
docker compose down
IMAGE_PREFIX=goungbast251/ docker compose pull
IMAGE_PREFIX=goungbast251/ docker compose up -d --no-build --wait
docker compose ps --format 'table {{.Service}}\t{{.Image}}\t{{.Status}}'
```

| 붙인 것 | 뜻 |
|---|---|
| `IMAGE_PREFIX=goungbast251/` | 이미지 이름이 `goungbast251/iot-...`가 된다 (앱 3개는 `:step2.4`, 도구는 `:step2`) |
| `pull` | 이미지를 Docker Hub에서 받는다 |
| `--no-build` | 빌드하지 말고 받은 이미지를 쓴다 |

**이렇게 보이면 성공**:

```
SERVICE         IMAGE                                      STATUS
bridge          goungbast251/iot-local:step2               Up 11 seconds
dashboard-api   goungbast251/iot-dashboard-api:step2.4     Up 11 seconds (healthy)
dynamodb        amazon/dynamodb-local:2.5.4                Up 17 seconds
elasticmq       softwaremill/elasticmq-native:1.6.11       Up 17 seconds
mosquitto       eclipse-mosquitto:2.0.20                   Up 17 seconds
moto            motoserver/moto:5.1.4                      Up 16 seconds
sensor-worker   goungbast251/iot-sensor-worker:step2.4     Up 11 seconds (healthy)
web             goungbast251/iot-web:step2.4               Up 5 seconds (healthy)
```

> 작업 환경에서는 연습용 레지스트리(`localhost:5001`)로 같은 순서를 해서 확인했다 (`IMAGE_PREFIX=localhost:5001/`). Docker Hub로 하면 그 자리에 `goungbast251/`이 나온다.

Docker Hub 웹(`https://hub.docker.com/r/goungbast251/iot-web/tags`)에 `step2.4` 태그가 보이면 끝이다.

---

## 12. 끄기 · 정리

시뮬레이터를 `quit`으로 끈 뒤 **T1**:

```bash
docker compose down
```

**이렇게 보이면 성공** (끝부분):

```
 Container iot-elasticmq-1 Removed
 Network iot_default Removing
 Network iot_default Removed
```

컨테이너 9개(init 포함)와 네트워크가 모두 지워진다. 이미지는 남는다.

확인:

```bash
docker ps -a --format '{{.Names}}' | grep '^iot-' || echo "iot 컨테이너 없음"
```

`iot 컨테이너 없음`이 나오면 된다.

> DynamoDB · ElasticMQ · moto는 메모리에만 저장하므로 `down` 하면 데이터도 사라진다. 다음 `up` 때 init이 큐 · 테이블을 다시 만든다.
> `:step2` · `:step2.3` · `:step2.4` 이미지는 남긴다 (step3에서 Docker Hub의 `step2.4`를 쓴다).

---

## 13. step2 방식과 비교

같은 일을 하는 명령 수 (`up.sh` · `down.sh` 안을 센 것):

| 하는 일 | step2 ~ 2.3 (`docker` 명령) | step2.4 (`docker compose` 명령) |
|---|---|---|
| 띄우기 | 네트워크 1 + `run` 9 + 초기화 `exec` 1(최대 30번 반복) + `sleep` = **11개** (`up.sh`) | **1개** (`up -d --build --wait`) |
| 이미지 빌드 | `build.sh` (따로) | `up --build`에 포함 |
| 순서 맞추기 | 명령 적는 순서 + `sleep 3` + 반복 루프 | `depends_on` 조건 3종 |
| 상태 · 로그 | `docker ps`, 컨테이너마다 `docker logs` | `compose ps`, `compose logs` (전부 한 번에) |
| 시뮬레이터 | `docker run -it --rm --name simulator --network iot-net --env-file docker/env.docker iot-simulator:step2` | `docker compose run --rm simulator` |
| 지우기 | `rm -f` 10개 + 네트워크 1 = **11개** (`down.sh`) | **1개** (`down`) |
| 레지스트리 이미지로 | `IMAGE_PREFIX=goungbast251/ TOOLS_TAG=step2 bash docker/up.sh` | `IMAGE_PREFIX=goungbast251/ docker compose up -d --no-build --wait` |
| 설정이 있는 곳 | `up.sh` · `down.sh` · `build.sh` 3곳 | `compose.yaml` 1곳 |

서비스를 하나 추가할 때도 step2는 `up.sh`(띄우기)와 `down.sh`(지우기)를 함께 고쳐야 했지만, Compose는 `compose.yaml`에 서비스 하나를 적으면 `up` · `ps` · `logs` · `down`이 모두 따라온다.

---

## 14. 문제 해결

#### P1. `yaml: line N: did not find expected key` / `services must be a mapping`

`compose.yaml`의 들여쓰기(빈칸)가 깨졌다. 손으로 고쳤다면 되돌린다:

```bash
git checkout -- compose.yaml
docker compose config --quiet && echo OK
```

`OK`가 나오면 5장부터 다시.

#### P2. `Bind for 0.0.0.0:1883 failed: port is already allocated` (8000 · 8080 · 8081도 같음)

앞 단계에서 `up.sh`로 띄운 컨테이너가 남아 있다.

```bash
bash docker/down.sh
docker compose up -d --build --wait
```

#### P3. init이 `Exited (1)` / bridge 등이 안 뜸

`up`이 아래처럼 끝난다 (init이 실패해서 뒤 서비스가 출발하지 않음):

```
 Container iot-dashboard-api-1 not started: condition "service_completed_successfully" of service "init" not met
service "init" didn't complete successfully: exit 1
```

이유를 본다:

```bash
docker compose logs init | tail -5
```

- `Could not connect to the endpoint URL` 이 계속 → 공개 이미지가 안 떴다. `docker compose ps -a`에서 dynamodb · elasticmq · moto가 `Up`인지 본다. `Exited`면 `docker compose logs dynamodb`.
- 그 밖이면 `docker compose down` 후 5장부터 다시.

#### P4. `pull access denied for iot-local, repository does not exist or may require 'docker login'`

step2 도구 이미지가 내 컴퓨터에 없다 (`compose.yaml`은 도구 이미지를 빌드하지 않는다). [step2 안내서 1장](step2-runbook.md)으로 만들거나, Docker Hub 것을 받는다:

```bash
docker pull goungbast251/iot-local:step2 && docker tag goungbast251/iot-local:step2 iot-local:step2
docker pull goungbast251/iot-simulator:step2 && docker tag goungbast251/iot-simulator:step2 iot-simulator:step2
```

#### P5. `docker: 'compose' is not a docker command`

Compose v2 플러그인이 없다. Docker Desktop을 최신으로 올리거나, Ubuntu(WSL)에 Docker Engine을 직접 설치했다면:

```bash
sudo apt-get update && sudo apt-get install -y docker-compose-plugin
docker compose version
```

#### P6. `down`에서 `Network iot_default Resource is still in use`

시뮬레이터를 `quit` 없이 창을 닫아 `docker compose run`으로 띄운 컨테이너가 남아 있다. `run`으로 띄운 컨테이너는 `down`이 지우지 않는다.

```bash
docker ps -a --filter label=com.docker.compose.project=iot --filter label=com.docker.compose.oneoff=True --format '{{.Names}}'
docker rm -f $(docker ps -aq --filter label=com.docker.compose.project=iot --filter label=com.docker.compose.oneoff=True)
docker compose down
```

첫 줄에 `iot-simulator-run-...`가 보이고, 마지막 줄 끝에 `Network iot_default Removed`가 나오면 된다.

#### P7. 화면은 뜨는데 숫자 · 그래프가 비어 있음, `/api`가 `502`

dashboard-api가 healthy가 아니다.

```bash
docker compose ps dashboard-api
docker compose logs --tail 20 dashboard-api
```

`(healthy)`가 될 때까지 기다린 뒤 새로고침. 계속 안 되면 `docker compose down` 후 5장부터.

#### P8. `--wait`가 오래 걸리다 `container ... is unhealthy` 로 끝남

어느 서비스인지 오류 줄에 나온다. 그 서비스 로그를 본다: `docker compose logs <서비스 이름>`. web이면 [step2.3 안내서 P4](step2.3-runbook.md#p4-web이-unhealthy).

#### P9. `docker compose pull`에서 `toomanyrequests`

Docker Hub가 로그인하지 않은 사용자의 내려받기 횟수를 제한한다. `docker login` 후 다시 하거나 몇 분 뒤 다시.

#### P10. `push.sh`에서 `denied: requested access to the resource is denied`

Docker Hub 로그인이 안 되어 있다. `docker login`으로 `goungbast251` 계정에 로그인 후 다시.

---

## 15. 결과 요약

작업 환경에서 이 문서의 명령을 그대로 실행한 결과다 (2026-11-17, Docker 29.9 · Compose 5.7).

| 항목 | 결과 |
|---|---|
| 띄우기 | `docker compose up -d --build --wait` **한 줄**, 빌드 캐시가 있을 때 약 20 ~ 40초 |
| 순서 | init `Exited (0)` → bridge · sensor-worker · dashboard-api `Started` → dashboard-api `Healthy` → web `Started` |
| 상태 | 앱 3개 `(healthy)` (`:step2.4`), init `Exited (0)`, 나머지 `Up` |
| 실행 사용자 | sensor-worker · dashboard-api `10001(app)`, web `101(nginx)` (step2.1 ~ 2.3 그대로) |
| 화면 · `/api` | `/` 200, `/api/sensors` 200 |
| 자동 검증 | `docker compose run --rm simulator python -m sim.verify` → **16개 중 16개 통과** (3분 17초) |
| 이미지 크기 | 136 · 184 · 19.8MB (step2.3과 같음, Dockerfile 변경 없음) |
| 레지스트리 이미지로 | `IMAGE_PREFIX=<레지스트리>/ docker compose pull` → `up -d --no-build --wait` → 앱 3개 healthy (연습 레지스트리로 확인) |
| 지우기 | `docker compose down` **한 줄**, 컨테이너 9개 + 네트워크 |
| 명령 수 | 띄우기 11개 → 1개, 지우기 11개 → 1개, 설정 파일 3곳 → 1곳 |

주의할 점:

- `docker compose run`으로 띄운 시뮬레이터는 `down`이 지우지 않는다 → **`quit`으로 끈다** (P6).
- 공개 이미지 4개에는 HEALTHCHECK가 없어 init에 "다시 하기"가 남아 있다. step3(Kubernetes)에서는 실제 AWS 서비스를 쓰므로 init 자체가 없어진다.
- step3에서는 `compose.yaml` 대신 Kubernetes YAML(Deployment · Service)을 쓴다. 서비스 이름으로 찾기(`dashboard-api:8000`), 환경 변수 파일, 비루트 실행, HEALTHCHECK(→ probe)는 그대로 옮겨 간다.
