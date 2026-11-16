# 워크로드 분석: 데이터센터 IoT 센서 모니터링

이 문서는 앱을 다른 환경(Docker · Kubernetes · AWS)으로 옮기기 전에 알아야 할 것을 정리한다: **무엇으로 이뤄졌고, 무엇이 있어야 돌고, 데이터가 어디에 남고, 밖에서 무엇을 정해 줘야 하는지.**

| 항목 | 내용 |
|---|---|
| 대상 | `iot-app` 레포 main, step1 (WSL 2 Ubuntu에서 직접 실행) |
| 확인 방법 | 레포의 코드 · 설정 파일 · requirements · package.json을 읽고, step1을 실제로 띄워 포트와 저장 위치를 확인했다 |
| 함께 볼 문서 | [기능명세서](functional-spec.md) (기능), [테스트 시나리오](test-scenarios.md) (확인 기준), [step1 안내서](step1-runbook.md) (실행 방법), [step2.x 보고서](step2x-report.md) (컨테이너 실행 사용자) |

---

## 1. 한 줄 정의

센서 측정값을 **받아서(수집) → 대기 줄에 넣고 → 검사 · 저장 · 이상 감지 · 알림을 한 뒤(처리) → 화면으로 보여 주는(조회)** 이벤트 처리형 웹 서비스다.

| 성격 | 내용 |
|---|---|
| 요청 형태 | 센서 쪽: 5초마다 들어오는 작은 메시지 (센서 6개 = 초당 1.2건). 화면 쪽: 3 · 5 · 10초마다 조회 |
| 처리 방식 | 비동기. 대기 줄(SQS)이 수집과 처리를 떼어 놓아, 처리가 멈춰도 값을 잃지 않는다 (4일 보관) |
| 상태 | 앱 프로그램(worker · API · web)은 **상태를 들고 있지 않다**. 상태는 모두 대기 줄 · 장부(DynamoDB)에 있다 → 여러 개 띄우거나 다시 띄워도 된다 |

---

## 2. 구성도

### 2.1 논리 구성 (데이터 흐름)

![데이터 흐름](images/spec/flow.png)

### 2.2 step1 배치도 (실제로 어디서 도는가)

![step1 배치도](images/workload/step1-layout.png)

### 2.3 구성 요소 분류

| 구분 | 구성 요소 | 다음 단계에서 |
|---|---|---|
| **우리 앱 (이미지로 만들 대상)** | sensor-worker, dashboard-api, web | 컨테이너 → Kubernetes Pod |
| 센서 역할 (클러스터 밖) | simulator | 노트북에서 계속 실행 |
| 로컬에서만 쓰는 대역 | Mosquitto(= IoT Core), rule_bridge(= IoT Rule), moto 서버(= SQS · SNS · DynamoDB) | AWS 관리형 서비스로 바뀜 |

---

## 3. 실행 조건

### 3.1 구성 요소별 언어 · 런타임 · 포트

| 구성 요소 | 언어 · 런타임 | 주요 라이브러리 (requirements 기준) | 실행 명령 (step1) | 포트 | 상태 |
|---|---|---|---|---|---|
| simulator | Python 3.10 이상 | paho-mqtt ≥2.1,<3 · PyYAML ≥6 | `python -m sim --publisher mqtt` (`simulator/`) | 없음 (MQTT로 나감) | 메모리: 센서별 seq · 시나리오 |
| Mosquitto | C (apt 패키지 `mosquitto`) | - | `sudo service mosquitto start` | **1883** (MQTT, 평문) | 없음 |
| rule_bridge | Python 3.10 이상 | paho-mqtt · boto3 ≥1.34 | `python local/rule_bridge.py` | 없음 | 파일: 규칙 에러 로그 |
| moto 서버 | Python 3.10 이상 | moto[server] ≥5.0 | `moto_server -p 5000` | **5000** (HTTP, AWS API 흉내) | 메모리: 큐 · 토픽 · 테이블 전부 |
| sensor-worker | Python 3.10 이상 | boto3 ≥1.34 · jsonschema ≥4.18 · prometheus-client ≥0.20 | `python -m app.main` (`services/sensor-worker/`) | **8081** (HTTP: /healthz, /metrics) | 없음 (임계치를 60초 캐시) |
| dashboard-api | Python 3.10 이상 | fastapi ≥0.110 · uvicorn[standard] ≥0.29 · boto3 · prometheus-client | `uvicorn app.main:app --port 8000` (`services/dashboard-api/`) | **8000** (HTTP: /api/*, /healthz, /metrics) | 없음 |
| web | Node.js **22.12 이상** (`package.json` engines) | react ^19.2 · vite ^8 · @vitejs/plugin-react ^6 | 개발: `npm run dev` / 빌드: `npm run build` | **5173** (개발 서버) | 없음 |

- **언어 버전 근거:** Python 코드가 `str | None` 같은 3.10 문법을 쓴다. Node는 `services/web/package.json`의 `"engines": {"node": ">=22.12.0"}`.
- **확인한 실제 버전:** 이 문서를 만든 환경에서 Python 3.13 · Node 22.23 · boto3 1.44 · fastapi 0.163 · uvicorn 0.54 · moto 5.2 · paho-mqtt 2.2 · vite 8.3. 컨테이너(step2)는 `python:3.12` · `node:22` 공식 기본판.
- **OS:** WSL 2 위 Ubuntu 22.04 이상 (기본 Python이 3.10 이상인 버전).
- **빌드가 필요한 것:** web만 (`npm run build` → `services/web/dist/`의 정적 파일). Python은 빌드 없이 부품 설치(`pip install`)만 한다.

### 3.2 누가 누구에게 연결하나

| 보내는 쪽 | 받는 쪽 | 방식 | 주소 (step1) |
|---|---|---|---|
| simulator | Mosquitto | MQTT 3.1.1, QoS 1, 토픽 `sensors/<id>/telemetry` | `localhost:1883` |
| rule_bridge | Mosquitto | MQTT 구독 `sensors/+/telemetry` | `localhost:1883` |
| rule_bridge | 대기 줄 | AWS SQS API (HTTP) | `localhost:5000` |
| sensor-worker | 대기 줄 · 장부 · 알림 | AWS SQS · DynamoDB · SNS API | `localhost:5000` |
| dashboard-api | 장부 | AWS DynamoDB API (읽기만) | `localhost:5000` |
| web (브라우저) | dashboard-api | HTTP `/api/*` (개발 서버가 넘겨 줌) | `localhost:5173` → `localhost:8000` |
| 운영자 | worker · API | HTTP `/healthz`, `/metrics` | `localhost:8081`, `localhost:8000` |

### 3.3 띄우는 순서와 이유

| 순서 | 무엇 | 먼저여야 하는 이유 |
|---|---|---|
| 1 | Mosquitto, moto 서버 | 다른 모두가 여기에 연결한다 |
| 2 | `init_aws.py` (큐 · 토픽 · 테이블 · 임계치 만들기) | 브리지 · worker는 시작할 때 큐가 없으면 바로 꺼진다 |
| 3 | rule_bridge, sensor-worker, dashboard-api | 서로 순서는 상관없다 |
| 4 | web | API가 없어도 뜨지만 화면에 "연결 실패"가 나온다 |
| 5 | simulator | 마지막. 먼저 켜면 브리지가 뜨기 전 값은 버려진다 (MQTT는 받을 사람이 없으면 저장하지 않음) |

---

## 4. 데이터가 저장되는 곳

### 4.1 저장소별

| 저장소 | 무엇 | 얼마나 남나 | step1 실제 위치 | 운영(AWS) |
|---|---|---|---|---|
| 대기 줄 `iot-ingest-queue` | 처리 전 측정값 | 처리되면 삭제, 최대 4일 | moto 메모리 | SQS |
| 대기 줄 `iot-ingest-dlq` | 3번 처리에 실패한 측정값 | 14일 | moto 메모리 | SQS |
| 알림 토픽 `iot-alert-topic` | 보내는 알림 (저장 안 함) | - | moto 메모리 | SNS |
| 로컬 알림함 `iot-alert-inbox` | Slack · 이메일 대신 받아 둔 알림 | 꺼내 보면 삭제 | moto 메모리 | (없음, 실제 Slack · 이메일) |
| `iot_thresholds` | 종류별 임계치 3줄 | 영구 | moto 메모리 | DynamoDB |
| `iot_sensor_state` | 센서별 최신 상태 1줄씩 | 영구 | moto 메모리 | DynamoDB |
| `iot_sensor_readings` | 모든 측정값 (그래프용) | **1시간** (TTL) | moto 메모리 | DynamoDB |
| `iot_anomalies` | 이상징후 (발생 · 악화 · 복구) | 영구 | moto 메모리 | DynamoDB |
| `iot_alert_history` | 보낸 알림 | 영구 | moto 메모리 | DynamoDB |
| `iot_alert_dedup` | 알림 중복 방지 표시 | **5분** (TTL) | moto 메모리 | DynamoDB |
| 규칙 에러 로그 | JSON이 아니거나 전달 실패한 메시지 | 계속 쌓임 | `out/iot-rule-errors.jsonl` | CloudWatch Logs |
| 프로그램 로그 | 시작 · 이상징후 · 오류 | - | 각 터미널 화면 | 컨테이너 로그 |

테이블의 키와 속성은 [기능명세서 5.5](functional-spec.md#55-dynamodb-테이블-6개).

### 4.2 꼭 알아야 할 것

- **step1의 모든 데이터는 moto 서버 메모리에만 있다.** moto를 끄면 대기 줄 · 장부 · 알림이 전부 사라지고, `init_aws.py`를 다시 해야 한다.
- 앱 프로그램(worker · API · web)은 디스크에 아무것도 쓰지 않는다 → 컨테이너로 옮길 때 **볼륨이 필요 없다**. (예외: Vite 미리보기 서버(step2 · 2.1의 web)는 시작할 때 설정 변환 임시 파일을 `node_modules/.vite-temp`에 쓴다. step2.1에서 비루트로 바꾸며 발견)
- 원본 측정값을 오래 보관하지 않는다 (1시간). 설계 결정 ([기능명세서 9.3](functional-spec.md#93-알려진-한계)).

---

## 5. 외부에서 지정하는 설정 항목

코드는 그대로 두고 **환경 변수와 설정 파일만 바꿔** 단계를 옮긴다. step1은 `local/env.local.sh`가 한꺼번에 넣어 주고, step2는 `docker/env.docker`가 같은 일을 한다.

### 5.1 공통 (AWS 연결, boto3 표준)

| 변수 | step1 값 | 쓰는 곳 | 뜻 · 운영에서 |
|---|---|---|---|
| `AWS_ENDPOINT_URL` | `http://localhost:5000` | bridge · worker · api · 로컬 도구 | 모든 AWS 요청을 보낼 주소. **운영에서는 비운다** (진짜 AWS로) |
| `AWS_ENDPOINT_URL_SQS` · `_SNS` · `_DYNAMODB` | (없음) | 같음 | 서비스별로 다른 주소 (step2에서 사용). 있으면 위 값보다 우선 |
| `AWS_DEFAULT_REGION` | `ap-northeast-2` | 같음 | 리전 |
| `AWS_ACCESS_KEY_ID` · `AWS_SECRET_ACCESS_KEY` | `test` · `test` | 같음 | 로컬은 아무 값. **운영에서는 비밀 정보** (step3: Kubernetes Secret) |

### 5.2 구성 요소별

| 구성 요소 | 변수 | 기본값 | step1 값 | 뜻 |
|---|---|---|---|---|
| simulator | `SIM_MQTT_HOST` · `SIM_MQTT_PORT` | `localhost` · 1883 (인증서 있으면 8883) | `localhost` · 1883 | MQTT 브로커 |
| | `SIM_MQTT_CLIENT_ID` | `iot-sensor-sim` | (기본) | MQTT 클라이언트 ID (IoT 정책과 맞춰야 함) |
| | `SIM_MQTT_CA` · `SIM_MQTT_CERT` · `SIM_MQTT_KEY` | 없음 | 없음 | 인증서 3개. 셋 다 있으면 TLS. **비밀 정보, 레포에 넣지 않음** |
| | `DASHBOARD_API_URL` | `http://localhost:8000` | (기본) | 자동 검증(`sim.verify`)이 결과를 확인할 주소 |
| rule_bridge | `MQTT_HOST` · `MQTT_PORT` | `localhost` · 1883 | `localhost` · 1883 | 구독할 브로커 |
| | `INGEST_QUEUE_NAME` | `iot-ingest-queue` | 같음 | 넣을 대기 줄 |
| sensor-worker | `ALERT_TOPIC_ARN` | **필수 (없으면 시작 안 함)** | `arn:aws:sns:ap-northeast-2:123456789012:iot-alert-topic` | 알림 토픽 |
| | `INGEST_QUEUE_NAME` / `INGEST_QUEUE_URL` | `iot-ingest-queue` / 없음 | 이름만 | 읽을 대기 줄 (URL이 있으면 URL 우선) |
| | `TABLE_PREFIX` | `iot_` | `iot_` | 테이블 이름 앞부분 |
| | `WORKER_HTTP_PORT` | **8080** | **8081** | /healthz · /metrics 포트 (로컬은 web과 겹치지 않게 8081) |
| | `SCHEMA_PATH` | 레포의 `schema/telemetry.v1.json` | (기본) | 검증에 쓸 스키마 파일 |
| | `THRESHOLD_REFRESH_SECONDS` | 60 | (기본) | 임계치 다시 읽는 주기 |
| | `SQS_MAX_MESSAGES` · `SQS_WAIT_SECONDS` | 10 · 20 | (기본) | 한 번에 받을 수 · 기다릴 초 |
| | `LOG_LEVEL` | `INFO` | (기본) | 로그 수준 |
| dashboard-api | `TABLE_PREFIX` | `iot_` | `iot_` | 테이블 이름 앞부분 |
| | `STALE_AFTER_SECONDS` · `OFFLINE_AFTER_SECONDS` | 15 · 60 | (기본) | 지연 · 응답 없음 기준 |
| | `CORS_ORIGINS` | 없음 | 없음 | 다른 주소의 화면에서 부를 때만 (운영은 같은 주소라 불필요) |
| web | `API_URL` | `http://localhost:8000` | (기본) | 개발 서버가 /api를 넘길 주소 (빌드 결과에는 안 들어감) |
| 로컬 초기화 | `INGEST_DLQ_NAME` · `ALERT_TOPIC_NAME` | `iot-ingest-dlq` · `iot-alert-topic` | 같음 | 만들 DLQ · 토픽 이름 |

### 5.3 설정 파일 · 실행 옵션

| 파일 · 옵션 | 쓰는 곳 | 내용 |
|---|---|---|
| `simulator/config/sensors.yaml` | simulator · 자동 검증 | 센서 목록, 주기 5초, 종류별 기준값 · 범위 · 이상값, burst 50건 |
| `python -m sim` 옵션 | simulator | `--publisher stdout\|file\|mqtt`, `--interval`, `--set 센서=시나리오`, `--duration`, `--no-console`, `--seed` |
| `services/sensor-worker/thresholds.json` | 로컬 초기화 | 임계치 초기값 (이미 있으면 덮어쓰지 않음). 실행 중 임계치는 `iot_thresholds` 테이블 값 |
| `schema/telemetry.v1.json` | simulator 테스트 · worker | 메시지 형식의 기준 |
| `python local/rule_bridge.py --error-log` | rule_bridge | 규칙 에러 로그 위치 (기본 `out/iot-rule-errors.jsonl`) |

### 5.4 비밀 정보

| 무엇 | step1 | 운영 (예정) |
|---|---|---|
| AWS 접근 키 | 가짜 값 `test` | IAM 최소 권한 사용자 키 → Kubernetes Secret |
| IoT 인증서 3개 | 쓰지 않음 | 노트북에만 보관, `.gitignore`로 레포 제외 (`*.pem`, `*.key`, `*.crt`, `certs/`) |

---

## 6. 다음 단계(컨테이너 · Kubernetes)로 옮길 때 영향

| 특성 | 내용 | 영향 |
|---|---|---|
| 상태 없음 | worker · API · web은 디스크에 쓰지 않는다 | 볼륨 불필요, 여러 개 띄우기 가능 |
| 설정은 환경 변수 | 위 5장 | 이미지는 하나, 환경마다 값만 바꿈 (step2: `--env-file`) |
| 상태 확인 주소 | worker `/healthz`(90초 안에 대기 줄 확인 못 하면 503), API `/healthz` | Kubernetes liveness · readiness 검사에 그대로 사용 |
| 안전한 종료 | worker는 종료 신호(SIGTERM)를 받으면 받은 묶음까지 처리하고 멈춘다 (최대 20초 대기) | Pod 종료 유예 시간 30초 이상 |
| 포트 | worker 8081(로컬) / 8080(기본), API 8000, web 80(step2) → 8080(step2.1부터, 비루트) | 컨테이너 포트 · 서비스 정의 |
| 실행 사용자 | step2.1부터 root 아님: Python 이미지 UID 10001, web UID 1000. 쓰는 곳은 브리지 `/app/out`, web `node_modules/.vite-temp`뿐 | Kubernetes `runAsNonRoot: true` 통과, 나중에 읽기 전용 루트 파일시스템을 켜면 이 폴더만 `emptyDir` |
| 확장 기준 | 대기 줄에 쌓인 수 | worker 자동 확장(KEDA, 예정) |
| 순서 의존 | 큐 · 테이블이 먼저 있어야 함 | 초기화를 배포 전에 (AWS에서는 미리 만들어 둠) |
| web 빌드 | Node로 빌드한 정적 파일만 필요 | step2는 node 이미지 하나에 빌드 도구까지 남김 → step2.3에서 node로 빌드 · nginx만 남김 |
