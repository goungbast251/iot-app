# step2.4 요약: `docker run` 스크립트 → `compose.yaml` (APP · DB 함께 실행)

자세한 따라 하기 · 실제 출력 · 문제 해결은 [step2.4 안내서](step2.4-runbook.md)에 있다. 이 문서는 컨테이너별로 **띄우는 방법이 어떻게 바뀌었는지, 그 뜻, 결과**만 모았다.

| 구분 | 띄우는 방법 | 커밋 |
|---|---|---|
| 개선 전 | `docker/up.sh` · `down.sh` (`docker run` 명령을 차례로 실행) | `9758511` (step2.3 끝) |
| 개선 후 | 레포 맨 위 `compose.yaml` + `docker compose` | `cbc0135` |

이미지는 바꾸지 않았다. 앱 3개의 Dockerfile · `.dockerignore`는 step2.3 그대로이고 태그만 `:step2.4`다 (크기 136 · 184 · 19.8MB 그대로). 도구 이미지(`iot-local` · `iot-simulator`)는 `:step2` 그대로.

확인: 작업 환경, 2026-11-17, Docker 29.9 · Compose 5.7.

---

## 0. 한눈에 보기

| 하는 일 | 개선 전 (`up.sh` · `down.sh`) | **개선 후 (Compose)** |
|---|---|---|
| 띄우기 | `docker` 명령 **11개** (네트워크 1 + `run` 9 + 초기화 `exec` 1, 반복 루프 · `sleep`) | **`docker compose up -d --build --wait` 1개** |
| 이미지 빌드 | `build.sh` 따로 | `up --build`에 포함 |
| 순서 맞추기 | 명령을 적은 순서 + `sleep 3` + 30번 반복 | `depends_on` 조건 (Compose가 지킴) |
| 상태 · 로그 | `docker ps`, 컨테이너마다 `docker logs <이름>` | `docker compose ps`, `docker compose logs` (전부 한 번에) |
| 시뮬레이터 | `docker run -it --rm --name simulator --network iot-net --env-file docker/env.docker iot-simulator:step2` | `docker compose run --rm simulator` |
| 지우기 | `docker` 명령 **11개** (`rm -f` 10 + 네트워크 1) | **`docker compose down` 1개** |
| 설정이 있는 곳 | `up.sh` · `down.sh` · `build.sh` 3곳 (컨테이너 이름을 두 번 적음) | `compose.yaml` 1곳 |

핵심 생각:

| 방식 | 하는 일 | 비유 |
|---|---|---|
| 개선 전: **명령형** | "네트워크 만들어, mosquitto 띄워, 3초 기다려, 초기화해, worker 띄워..." 를 **순서대로 시킨다** | 손님이 올 때마다 상 차리는 순서를 말로 하나하나 시킨다 |
| 개선 후: **선언형** | "이 10개가 있어야 하고, 이건 저게 끝난 뒤에" 를 **파일에 적어 둔다**. 순서 · 명령은 Compose가 정한다 | 배치도 한 장을 주면 그대로 차려 준다 |

Kubernetes(step3 · 4)도 선언형이다. `compose.yaml`의 서비스 하나가 나중에 Deployment + Service 하나가 된다.

바뀌지 않은 것: 하는 일 · 화면 · 주소(`localhost:8080`), 컨테이너끼리 찾는 이름(`mosquitto` · `dynamodb` · `elasticmq` · `moto` · `dashboard-api`), `docker/env.docker`, 비루트 실행(10001 · 10001 · 101). 확인 결과: 앱 3개 healthy, 자동 검증 16/16.

---

## 1. 공통: 네트워크 · 환경 변수 · 이미지 이름

### 1.1 바뀐 것

**개선 전 (`up.sh`)**

```bash
E=(--network iot-net --env-file docker/env.docker)
P="${IMAGE_PREFIX:-}"
T="${IMAGE_TAG:-step2.3}"
TT="${TOOLS_TAG:-$T}"
docker network inspect iot-net >/dev/null 2>&1 || docker network create iot-net
```

**개선 후 (`compose.yaml`)**

```yaml
name: iot

x-app-env: &app-env
  env_file: docker/env.docker

services:
  sensor-worker:
    <<: *app-env
    image: ${IMAGE_PREFIX:-}iot-sensor-worker:${IMAGE_TAG:-step2.4}
    # ...
```

### 1.2 의미

| 바뀐 곳 | 개선 전 → 개선 후 | 의미 |
|---|---|---|
| 네트워크 | `docker network create iot-net` + 모든 `run`에 `--network iot-net` → (적지 않음) | Compose가 프로젝트마다 네트워크(`iot_default`)를 만들어 모든 서비스를 넣고, `down` 때 지운다 |
| 찾는 이름 | `--name sensor-worker` → 서비스 이름 `sensor-worker:` | Compose 네트워크 안에서 **서비스 이름이 주소**가 된다. step2 컨테이너 이름과 똑같이 지어서 `env.docker` · `nginx.conf`를 그대로 쓴다 |
| 환경 변수 | 배열 `E`에 `--env-file` → `env_file:` (YAML 앵커 `&app-env`, `<<: *app-env`로 5곳에서 같이 씀) | 같은 설정을 한 번만 적는다 |
| 이미지 이름 | 셸 변수 `P` · `T` · `TT` → `${IMAGE_PREFIX:-}` · `${IMAGE_TAG:-step2.4}` · `${TOOLS_TAG:-step2}` | 변수 이름은 `up.sh`와 같다. `${변수:-기본값}`: 변수가 없으면 기본값 |
| 컨테이너 이름 | `sensor-worker` → `iot-sensor-worker-1` | `<프로젝트 이름>-<서비스 이름>-<번호>`. 명령에서는 서비스 이름으로 부른다 (`docker compose exec sensor-worker ...`) |

---

## 2. 공개 이미지 4개 (mosquitto · dynamodb · elasticmq · moto)

### 2.1 바뀐 것

**개선 전**

```bash
docker run -d --name mosquitto --network iot-net -p 1883:1883 eclipse-mosquitto:2.0.20 mosquitto -c /mosquitto-no-auth.conf
docker run -d --name dynamodb  --network iot-net amazon/dynamodb-local:2.5.4 -jar DynamoDBLocal.jar -inMemory -sharedDb
docker run -d --name elasticmq --network iot-net softwaremill/elasticmq-native:1.6.11 -Dnode-address.host=elasticmq
docker run -d --name moto      --network iot-net motoserver/moto:5.1.4
```

**개선 후**

```yaml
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
```

### 2.2 의미

| `docker run` | `compose.yaml` | 뜻 |
|---|---|---|
| 이미지 이름 | `image:` | 같은 버전 그대로 |
| 이미지 뒤의 명령 | `command:` | 이미지 기본 명령 대신 실행 (그대로 옮김) |
| `-p 1883:1883` | `ports: ["1883:1883"]` | 내 컴퓨터 포트 : 컨테이너 포트. dynamodb · elasticmq · moto는 네트워크 안에서만 쓰므로 적지 않음 (step2와 같음) |
| `-d` | `up -d` | 뒤에서 실행 |

내용은 한 글자도 바뀌지 않고 **적는 자리만** 바뀌었다.

---

## 3. 초기화 (큐 · 토픽 · 테이블 만들기)

### 3.1 바뀐 것

**개선 전** — 계속 켜 둔 `tools` 컨테이너 안에서 실행

```bash
docker run -d --name tools "${E[@]}" ${P}iot-local:$TT sleep infinity
sleep 3
for i in $(seq 1 30); do
  if out=$(docker exec tools python local/init_aws.py 2>&1); then echo "$out"; break; fi
  echo "아직 준비 중... ($i)"; sleep 2
done
```

**개선 후** — 한 번 돌고 끝나는 `init` 서비스

```yaml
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
```

### 3.2 의미

| 바뀐 곳 | 개선 전 → 개선 후 | 의미 |
|---|---|---|
| 실행 방식 | `sleep infinity`로 켜 둔 `tools`에 `docker exec` → `init` 서비스가 직접 실행하고 **끝남** | 할 일이 끝나면 꺼진다. `ps -a`에 `Exited (0)` = 성공 |
| 기다리기 | `sleep 3` → `depends_on: [공개 이미지 4개]` | 4개가 **켜진 뒤에** init이 출발한다 |
| 다시 하기 | 셸 스크립트 안 → `command:` 안 (같은 반복 루프) | 공개 이미지 4개에 HEALTHCHECK가 없어 "켜짐"과 "요청을 받을 수 있음" 사이에 몇 초 틈이 있다. 그 틈을 메우려고 남겼다 |
| 실패하면 | 30번 실패해도 **루프를 빠져나와 앱을 그대로 띄움** (큐가 없는 채로) → 종료 코드 1 (`exit 1`) | 실패가 바로 드러난다. 뒤 서비스가 출발하지 않고 `up`이 `service "init" didn't complete successfully: exit 1`로 끝난다 |
| `$$` | `$` → `$$` | `compose.yaml` 안에서 `$`는 Compose 변수 자리다. 셸의 `$`를 쓰려면 `$$` |
| 다시 켜기 | (없음) → `restart: "no"` | 한 번 하는 일이므로 다시 켜지 않는다 |

---

## 4. 앱 4개 (bridge · sensor-worker · dashboard-api · web)

### 4.1 바뀐 것

**개선 전** — 초기화 루프 다음 줄에 적어서 순서를 맞춤

```bash
docker run -d --name bridge        "${E[@]}" ${P}iot-local:$TT
docker run -d --name sensor-worker "${E[@]}" -p 8081:8081 ${P}iot-sensor-worker:$T
docker run -d --name dashboard-api "${E[@]}" -p 8000:8000 ${P}iot-dashboard-api:$T
docker run -d --name web           --network iot-net -p 8080:$WEB_PORT ${P}iot-web:$T
```

**개선 후** — 무엇이 끝난 뒤에 뜰지를 적음

```yaml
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

  # dashboard-api: sensor-worker와 같은 모양 (포트 8000, services/dashboard-api/Dockerfile)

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
```

### 4.2 의미

| 바뀐 곳 | 개선 전 → 개선 후 | 의미 |
|---|---|---|
| 순서 | 적은 순서대로 바로 실행 → `depends_on` + `condition` | 아래 그림 · 표. 사람이 아니라 Compose가 지킨다 |
| 빌드 | `build.sh`(따로) → `build: {context: ., dockerfile: ...}` | `up --build`가 앱 3개를 빌드해 `image:` 이름(`:step2.4`)을 붙인다. Dockerfile은 step2.3 그대로라 빌드 캐시로 몇 초 |
| 다시 켜기 | (없음) → `restart: unless-stopped` | 앱이 오류로 꺼지면 다시 켠다 (내가 끈 것은 그대로). Kubernetes가 Pod를 다시 띄우는 것과 비슷 |
| web 포트 | `-p 8080:$WEB_PORT` (step2면 80) → `"8080:8080"` | step2.1부터 web은 비루트라 8080 하나로 고정 |
| 그대로 | 포트 8081 · 8000, `env_file`, 이미지 내용 | |

순서 (화살표 = 앞이 조건을 채워야 뒤가 출발):

```
mosquitto ─┐
dynamodb  ─┤
elasticmq ─┼─(켜짐)─▶ init ─(종료 코드 0)─▶ bridge
moto      ─┘                              ├▶ sensor-worker
                                          └▶ dashboard-api ─(healthy)─▶ web
```

| 조건 | 뜻 | 쓴 곳 | 개선 전에 대신 하던 것 |
|---|---|---|---|
| `service_started` (목록만 적으면 이것) | 상대가 **켜지기만** 하면 | init → 공개 이미지 4개 | `sleep 3` |
| `service_completed_successfully` | 상대가 **끝나고 종료 코드 0** | bridge · sensor-worker · dashboard-api → init | 반복 루프 다음 줄에 적기 (실패해도 진행됨) |
| `service_healthy` | 상대 HEALTHCHECK가 **healthy** | web → dashboard-api | (없음. web이 먼저 뜨면 dashboard-api가 뜰 때까지 `/api`가 502) |

실제 `up` 출력도 이 순서였다: `init-1 Exited` → bridge · sensor-worker · dashboard-api `Started` → dashboard-api `Healthy` → web `Started`.

---

## 5. 시뮬레이터

### 5.1 바뀐 것

**개선 전**

```bash
docker run -it --rm --name simulator --network iot-net --env-file docker/env.docker iot-simulator:step2
docker run --rm --network iot-net --env-file docker/env.docker iot-simulator:step2 python -m sim.verify
```

**개선 후**

```yaml
  simulator:
    <<: *app-env
    image: ${IMAGE_PREFIX:-}iot-simulator:${TOOLS_TAG:-step2}
    profiles: [sim]
    stdin_open: true
    tty: true
    depends_on: [mosquitto, dashboard-api]
```

```bash
docker compose run --rm simulator
docker compose run --rm simulator python -m sim.verify
```

### 5.2 의미

| 바뀐 곳 | 개선 전 → 개선 후 | 의미 |
|---|---|---|
| 언제 뜨나 | 직접 `docker run` 할 때만 → `profiles: [sim]` | `up`에 포함되지 않는다. `run`으로 부를 때만 뜬다 (전체를 띄울 때 시뮬레이터가 저절로 데이터를 보내지 않게) |
| 키보드 입력 | `-it` → `stdin_open: true` · `tty: true` | 명령(`set` · `drop` · `quit`)을 입력받는다 |
| 긴 옵션 | `--network` · `--env-file` · 이미지 이름 → 서비스 이름 하나 | 옵션은 `compose.yaml`에 이미 적혀 있다 |
| 다른 명령 | 이미지 뒤에 `python -m sim.verify` → `run simulator` 뒤에 같은 명령 | 자동 검증도 같은 설정으로 |

주의: `run`으로 띄운 컨테이너는 `docker compose down`이 지우지 않는다. 창을 그냥 닫으면 남아서 네트워크도 안 지워진다 → **`quit`으로 끈다** ([안내서 P6](step2.4-runbook.md#p6-down에서-network-iot_default-resource-is-still-in-use)).

---

## 6. 끄기 · 레지스트리 이미지로 띄우기

| 하는 일 | 개선 전 | 개선 후 |
|---|---|---|
| 지우기 | `docker rm -f simulator web dashboard-api sensor-worker bridge tools moto elasticmq dynamodb mosquitto` + `docker network rm iot-net` | `docker compose down` |
| Docker Hub 이미지로 | `IMAGE_PREFIX=goungbast251/ TOOLS_TAG=step2 bash docker/up.sh` | `IMAGE_PREFIX=goungbast251/ docker compose pull` → `IMAGE_PREFIX=goungbast251/ docker compose up -d --no-build --wait` |
| Docker Hub에 올리기 | `IMAGES="sensor-worker dashboard-api web" bash docker/push.sh` (태그 step2.3) | 같은 스크립트에 `STAGE=step2.4` (태그 step2.4) |

`down`은 `compose.yaml`에 적힌 서비스를 보고 지우므로, 서비스를 추가해도 지우는 목록을 따로 고칠 필요가 없다. 개선 전에는 `up.sh`와 `down.sh`를 함께 고쳐야 했다.

---

## 7. 정리

| 항목 | 개선 전 | 개선 후 |
|---|---|---|
| 띄우기 · 지우기 명령 | 11개 · 11개 | **1개 · 1개** |
| 띄우기 시간 | (재지 않음) | 약 20 ~ 40초 (빌드 캐시 있음, 빌드 · healthy 기다림 포함) |
| 초기화 실패 시 | 앱이 그대로 뜸 (큐 없이) | 앱이 뜨지 않고 `up`이 오류로 끝남 |
| 앱이 오류로 꺼지면 | 꺼진 채로 | 다시 켬 (`restart: unless-stopped`) |
| 결과 | 자동 검증 16/16 | 앱 3개 healthy, 사용자 10001 · 10001 · 101, `/` · `/api/sensors` 200, **자동 검증 16/16** (3분 17초) |

- 이미지 · 앱 코드는 그대로이고 **띄우는 방법만** 바뀌었다. 그래서 단계별 비교 기준(이미지 크기 · 빌드 시간)은 step2.3과 같다.
- step3(EC2 위 Kubernetes)에서 그대로 옮겨 가는 것: 서비스 이름으로 찾기(`dashboard-api:8000` → Kubernetes Service), 환경 변수 파일(→ ConfigMap · Secret), 비루트 실행(→ `runAsNonRoot`), HEALTHCHECK(→ probe), 다시 켜기(→ Deployment).
- step3에서 없어지는 것: 공개 이미지 4개와 init. 실제 IoT Core · SQS · DynamoDB · SNS를 쓰므로 큐 · 테이블은 미리 만들어 둔다.
