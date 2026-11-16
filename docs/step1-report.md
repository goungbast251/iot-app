# Step 1 결과 보고서: 컨테이너 없이 로컬에서 전체 흐름 구현 · 검증

| 항목 | 내용 |
|---|---|
| 프로젝트 | 데이터센터 IoT 센서 모니터링 시스템 (최종 목표: AWS EKS Auto Mode) |
| 단계 | step1: 이미지 · 컨테이너 없이 로컬에서 모든 시나리오 실행 |
| 기간 | 2026-11-15 ~ 2026-11-16 |
| 저장소 | `goungbast251/iot-app` (main) |
| 결과 | 시뮬레이터 → 수집 → 처리 → 저장 → 알림 → API → 화면까지 끝까지 동작, 자동 테스트 71개 통과 (11/16 시나리오 자동 검증 추가 후), 시나리오 자동 검증 TC-01 ~ TC-16 통과 |

---

## 1. 요약

센서 6개를 흉내 내는 시뮬레이터부터 대시보드 화면까지, 데이터가 지나가는 모든 구성 요소를 만들었다.
AWS 서비스는 11/19부터 쓸 수 있으므로, 각 서비스를 로컬 대체물로 바꿔 끼워 실행했다.
**앱 코드는 실제 AWS에서도 그대로 쓴다.** 연결 대상은 boto3 표준 환경 변수 `AWS_ENDPOINT_URL` 하나로만 바뀐다.

| 구성 요소 | 역할 | 코드(줄) | 테스트 |
|---|---|---|---|
| simulator | 가상 센서 6개, 실행 중 시나리오 전환, 시나리오 자동 검증 | 801 (+ verify.py) | 28 |
| local | IoT Rule 대체 브리지, 로컬 AWS 초기화, 확인 도구 | 426 | 8 |
| sensor-worker | SQS 소비 → 검증 · 저장 · 임계치 감지 · 알림 | 661 | 24 |
| dashboard-api | 대시보드용 읽기 API (FastAPI) | 374 | 11 |
| web | 대시보드 화면 (React + Vite), 한 화면에 센서 6개 | 785 | 화면 캡처 검증 |
| **합계** | | **3,047** | **70** |

끝까지 실행한 결과 (모든 시나리오, 주기 1초):

- 시뮬레이터 발행 **272건 = 처리 271건 + IoT Rule에서 걸러진 1건**, 유실 0
- 알림 7건이 설계한 순서대로 발송 (발생 → 악화 → 복구), 1회 튀는 값(spike)은 알림 없음
- 처리 실패 0, DLQ 0, 센서 측정 → 처리 완료 평균 **약 0.16초**

![위험 2개와 응답 지연 1개가 있는 대시보드. 그래프 하나에 마우스를 올려 6개 그래프가 같은 시각(01:42:53)을 짚은 상태](images/step1-alerts.png)

위: 위험 2개(빨간 위 테두리)와 응답 지연 1개. 그래프 하나에 마우스를 올리면 6개 그래프가 같은 시각을 짚고 칸마다 그 시각의 값이 뜬다. 오른쪽 이상징후에는 5분 안에 반복된 알림이 "알림 생략"으로 기록돼 있다.

---

## 2. 범위와 계획 변경

### 2.1 단계별 계획 (11/15 수정)

| 단계 | 실행 환경 | 상태 |
|---|---|---|
| **step1** | **로컬 직접 실행 (이미지 · 컨테이너 사용 안 함)** | **완료** |
| step2 | Docker 이미지 · 컨테이너만 사용 (compose 없이 `docker run`) | 완료 ([안내서](step2-runbook.md)) |
| step2.1 | root가 아닌 사용자로 실행 | 완료 ([보고서](step2x-report.md#1-step21-root가-아닌-사용자로-실행)) |
| step2.2 | 빌드 속도 최적화 (Dockerfile 명령 순서, 빌드 캐시) | |
| step2.3 | 이미지 크기 최적화 (멀티 스테이지, 베이스 이미지 선택, 빌드 컨텍스트 제외) | |
| step2.4 | Compose로 APP · DB 함께 실행 | |
| step3 | EC2 위 Kubernetes + 실제 AWS 서비스 (EKS 사용 안 함) | 11/19 이후 |
| step4 | AWS 전체 (EKS Auto Mode) | |

### 2.2 범위에서 뺀 것 (11/15 결정)

- **CI/CD(Jenkins, Argo CD)와 Terraform 제외.** 배포는 `kubectl apply -k`(Kustomize)로 직접 하고, IoT Thing · 인증서는 콘솔에서 만든다.
- 이미지 태그 `latest` 금지 규칙은 유지한다 (어떤 버전이 떠 있는지 알 수 있게).

### 2.3 개발 순서

데이터가 흐르는 방향 그대로 만들었다. 앞 단계가 다음 단계의 테스트 입력이 되도록 하기 위해서다.

```
simulator → (브리지 · 로컬 AWS) → sensor-worker → dashboard-api → web
```

---

## 3. 아키텍처

### 3.1 실제 AWS와 step1 로컬의 대응

| 실제 AWS (step3~4) | step1 로컬 대체 | 비고 |
|---|---|---|
| IoT Core (MQTT, X.509) | Mosquitto `:1883` (평문) | 같은 시뮬레이터 코드, 인증서 유무로 전환 |
| IoT Rule `iot_ingest_to_sqs` | `local/rule_bridge.py` | 실제 규칙 SQL과 같은 동작 |
| IoT Rule 에러 액션 → CloudWatch Logs | `out/iot-rule-errors.jsonl` | |
| SQS · SNS · DynamoDB | moto 서버 `:5000` | boto3 `AWS_ENDPOINT_URL`로 전환 |
| SNS → Slack(Q Developer) · 이메일 | SNS → `iot-alert-inbox` 큐 | 로컬 전용 알림 확인 통로 |
| ALB `/api` → dashboard-api, `/` → web | Vite 개발 서버가 `/api`를 `:8000`으로 프록시 | |

### 3.2 데이터 흐름

```mermaid
flowchart LR
    SIM[simulator<br/>센서 6개] -->|MQTT QoS 1<br/>sensors/ID/telemetry| BRK[(Mosquitto<br/>= IoT Core)]
    BRK --> BR[rule_bridge<br/>= IoT Rule]
    BR -->|JSON + received_at| Q[(SQS<br/>iot-ingest-queue)]
    BR -.->|JSON 아님| ERR[규칙 에러 로그]
    Q --> W[sensor-worker]
    Q -.->|3번 실패| DLQ[(iot-ingest-dlq)]
    W --> DB[(DynamoDB<br/>테이블 6개)]
    W -->|알림| SNS[(SNS<br/>iot-alert-topic)]
    SNS --> IN[(iot-alert-inbox<br/>= Slack · 이메일)]
    DB --> API[dashboard-api<br/>FastAPI :8000]
    API --> WEB[web<br/>React :5173]
```

### 3.3 설계 원칙

1. **앱 코드는 단계마다 같다.** 발행 대상(stdout / file / MQTT)은 인터페이스로, AWS 대상은 `AWS_ENDPOINT_URL`로만 바꾼다.
2. **worker는 상태를 갖지 않는다.** 순서 · 중복 · 동시성은 모두 DynamoDB 조건부 쓰기로 처리한다. 그래야 step3~4에서 KEDA로 여러 개를 띄워도 안전하다.
3. **고쳐도 같은 결과인 실패와 일시적 실패를 나눈다.** 스키마 위반은 재시도해도 같으므로 바로 버리고, DynamoDB · SNS 오류만 SQS 재전달 → DLQ로 보낸다.
4. **메시지 형식은 한 파일이 기준이다.** `schema/telemetry.v1.json`을 시뮬레이터 테스트와 worker가 같이 쓴다 (계약 테스트).

---

## 4. 메시지 계약: 스키마 v1

11/11에 정한 `schema/telemetry.v1.json` (JSON Schema 2020-12, `additionalProperties: false`).

```json
{"v":1,"msg_id":"3f2b8c1e-5d4a-4e7b-9c21-7d4e5f6a8b90","sensor_id":"temp-r01-01","type":"temp",
 "value":24.7,"unit":"C","ts":"2026-11-19T05:12:30.123Z","seq":1763529150123}
```

| 필드 | 규칙 | 이유 |
|---|---|---|
| `msg_id` | UUID v4 | 같은 메시지가 다시 왔는지(재전달 · 중복) 구분 |
| `sensor_id` | `<타입>-r<랙>-<번호>` | 토픽과 화면의 랙 배치에 그대로 사용 |
| `unit` | 타입별 고정 (temp `C`, humidity `%`, power `kW`) | 단위 불일치를 스키마에서 거름 |
| `value` | 타입별 물리 범위 (temp −40~100 등) | 불가능한 값을 거름. 경고 · 위험 임계치는 별도 테이블 |
| `seq` | 센서별 1씩 증가, **시작값 = 시뮬레이터 시작 시각(Unix ms)** | 1부터 세면 재시작 후 seq가 작아져 "seq가 클 때만 갱신" 조건에 모든 메시지가 막힘 |
| `received_at` | IoT Rule이 `timestamp()`로 붙임 | 센서 시계와 무관한 서버 기준 수신 시각 → 끊김 판정에 사용 |

IoT Rule SQL: `SELECT *, timestamp() AS received_at FROM 'sensors/+/telemetry'`

- SELECT에 `*` 외의 값이 있으면 규칙 엔진이 JSON 파싱을 해야 하므로, JSON이 아닌 메시지는 규칙에서 실패해 SQS까지 가지 않는다 (AWS 문서로 확인). 브리지도 똑같이 동작하게 만들었다.
- 규칙이 토픽을 본문에 넣지 않고 스키마가 추가 필드를 막으므로, worker는 토픽과 `sensor_id`를 비교하지 않고 `sensor_id` 형식만 검증한다.

---

## 5. 구성 요소별 설계와 구현

### 5.1 simulator (`simulator/`)

| 항목 | 내용 |
|---|---|
| 센서 | 랙 2개 × 온도 · 습도 · 전력 = 6개, 기본 5초 주기 |
| 값 모델 | 기준값으로 당기는 랜덤 워크 + 노이즈 → 실제 센서처럼 부드러운 그래프 |
| 연결 | 프로세스 1개 = MQTT 연결 1개 = 인증서 1개 (게이트웨이 역할), QoS 1 |
| 발행 대상 | `Publisher` 인터페이스: stdout · file(JSONL) · mqtt |
| MQTT | `paho-mqtt` 2.x. 인증서 3개를 주면 mTLS(IoT Core 8883), 없으면 평문(로컬 1883) |

**시나리오 (실행 중 터미널 명령으로 센서별 전환)**

| 시나리오 | 동작 | 검증 대상 |
|---|---|---|
| normal | 정상 범위 | 기본 흐름 |
| spike | 1회만 임계 초과 후 자동 normal | 연속 3회 조건에 안 걸리는지 |
| sustained | 계속 초과 | 알림 발송, 중복 방지 |
| drift | 매 주기 상승 | 경고 → 위험 악화 알림 |
| invalid | seq 누락 → 단위 불일치 → 값 타입 → 범위 밖 → ts 형식 → JSON 아님 (반복) | 스키마 검증, IoT Rule 에러 |
| duplicate | 같은 메시지 2번 | 중복 무시 |
| out_of_order | 2건씩 순서 뒤집기 | 늦은 메시지 무시 |
| burst | 주기당 50건 | 처리량 (step3에서 KEDA) |
| drop / resume | 센서 발행 중지 · 재개 | 끊김 판정, 수집 경로 장애 |

```
> set temp-r01-01 sustained     # 센서 하나만 전환
> drop all                      # 전체 중지
> list                          # 센서별 현재 상태
```

**설계 선택**
- MQTT 라이브러리를 처음 계획한 `awsiotsdk` 대신 `paho-mqtt`로 바꿨다. `awsiotsdk`는 IoT Core 전용이라 로컬 Mosquitto에 붙이기 어렵고, `paho-mqtt`는 같은 코드로 둘 다 연결된다.
- 인증서는 IAM 키 방식(SigV4) 대신 X.509를 쓴다. 기기에 사람의 AWS 키를 넣지 않는다는 IoT 보안 원칙을 지키기 위해서다.

### 5.2 local: 로컬 AWS 대체 환경 (`local/`)

| 파일 | 역할 |
|---|---|
| `init_aws.py` | 큐(보관 4일, maxReceiveCount 3) · DLQ(14일) · SNS 토픽 · DynamoDB 테이블 6개(TTL) · 임계치 초기값 · 알림 확인 큐 생성. 여러 번 실행해도 안전. `AWS_ENDPOINT_URL`이 비어 있으면 실행 거부 (실수로 실제 AWS에 만들지 않도록) |
| `rule_bridge.py` | IoT Rule 대체: JSON 객체면 `received_at`을 붙여 SQS로, 아니면 에러 로그 |
| `sqs_tool.py` | 큐 · DLQ 메시지 수 확인, 꺼내 보기 |
| `show.py` | 센서 상태 · 받은 알림 · 이상징후 · 임계치 보기 |
| `env.local.sh` | 로컬 환경 변수 |

- 임계치 초기값은 이미 있는 항목을 덮어쓰지 않는다 (손으로 바꾼 값 보존).

### 5.3 sensor-worker (`services/sensor-worker/`)

**메시지 하나 처리 순서**

```mermaid
flowchart TD
    A[SQS 수신] --> B{① 스키마 검증}
    B -->|위반| X[로그 + 지표 + 삭제<br/>재시도해도 같음]
    B -->|통과| C[② 이력 저장<br/>늦은 · 중복 메시지도]
    C --> D[③ 임계치로 수준 판정<br/>ok / warn / crit]
    D --> E{④ 상태 갱신<br/>seq가 더 클 때만}
    E -->|조건 실패 + 다른 msg_id| S[늦은 메시지 → 끝]
    E -->|조건 실패 + 같은 msg_id| R[재전달 · 중복<br/>저장된 상태로 ⑤]
    E -->|성공| F{⑤ 알림 수준 전환?}
    R --> F
    F -->|없음| Z[SQS에서 삭제]
    F -->|발생 · 악화 · 복구| G{⑥ 중복 방지<br/>5분 안에 같은 알림?}
    G -->|처음| H[SNS 발행] --> I[이상징후 · 알림 이력 저장] --> Z
    G -->|중복| J[이상징후만 기록<br/>알림 생략] --> Z
    H -.->|SNS 실패| K[중복 방지 키 해제 + 예외<br/>→ 삭제 안 함 → 재전달]
```

**알림 규칙 (11/16 확정)**

| 타입 | 경고 | 위험 |
|---|---|---|
| 온도 (°C) | ≥ 30 | ≥ 33 |
| 습도 (%) | ≤ 30 또는 ≥ 70 | ≤ 20 또는 ≥ 78 |
| 전력 (kW) | ≥ 6 | ≥ 7 |

- **연속 3회** 넘어야 발생 (5초 주기면 15초). 1회 튀는 값은 무시.
- **악화**(경고 → 위험)는 알리고, **완화**(위험 → 경고)는 알리지 않는다 (경계에서 깜빡일 때 알림 폭주 방지).
- **복구**(정상으로 돌아옴)도 알린다 → "언제 끝났는지"가 Slack에 남는다.
- **같은 센서 · 같은 수준 알림은 5분 동안 다시 보내지 않는다.** 이상징후 기록은 남기고 "알림 생략"으로 표시.
- 시뮬레이터 이상값(온도 35, 습도 80, 전력 7.5)은 위험, drift는 경고를 거쳐 위험으로 올라가도록 맞췄다.

**알림 형식** (SNS `MessageStructure=json` 하나에 받는 곳별 본문)

| 받는 곳 | 형식 | 예 |
|---|---|---|
| Slack (Amazon Q Developer) | 사용자 정의 알림 JSON (`version "1.0"`, `source "custom"`, `content.title/description`), AWS 문서로 확인 | `:red_circle: [CRIT] temp-r01-01 35.2C` |
| 이메일 | 한국어 문장 | "랙 r01 온도 센서(temp-r01-01)가 35.2C로 위험 기준(33C)을 3회 연속 넘었습니다." |

**지표** (`/metrics`): 처리 결과(processed · stale · duplicate · invalid), 스키마 위반 이유별 수, 알림 이벤트, 일시적 실패, 처리 시간, 측정 → 처리 지연. `/healthz`는 최근 90초 안에 SQS를 확인했는지로 판단한다.

### 5.4 데이터 모델: DynamoDB 테이블 6개

| 테이블 | 파티션 키 | 정렬 키 | 내용 | 키를 이렇게 정한 이유 |
|---|---|---|---|---|
| `iot_thresholds` | `sensor_type` | | 경고 · 위험 상하한, 연속 횟수, 중복 방지 시간 | worker가 60초마다 다시 읽음 → 재배포 없이 임계치 변경 |
| `iot_sensor_state` | `sensor_id` | | 마지막 seq · msg_id · 값 · 수신 시각, 현재 수준, 알림 수준, 연속 초과 횟수 | 조건부 쓰기(`last_seq < :seq`)의 기준 |
| `iot_sensor_readings` | `sensor_id` | `<측정 ms 13자리>#<seq>` | 측정값, TTL 1시간 | 시각순 정렬 + 같은 ms에 여러 건(burst)이어도 겹치지 않음, duplicate는 같은 키라 한 줄 |
| `iot_anomalies` | `day` (UTC) | `<ms>#<sensor_id>#<seq>` | 발생 · 악화 · 복구, 알림 보냄 여부 | "최근 N시간 전체 센서"를 Query 한두 번으로 |
| `iot_alert_dedup` | `<sensor_id>#<수준>` | | 만료 시각 (TTL) | 조건부 쓰기로 여러 worker 중 한 곳만 발송 |
| `iot_alert_history` | `day` (UTC) | 위와 같음 | 보낸 알림, SNS 메시지 ID | |

### 5.5 dashboard-api (`services/dashboard-api/`)

| API | 내용 |
|---|---|
| `GET /api/sensors` | 센서별 현재 값 · 수준 · 알림 상태 · **끊김 판정** + 요약 |
| `GET /api/readings?minutes=1~60` | **모든 센서**의 그래프 데이터 + 임계치 + x축 범위 (대시보드가 6개 그래프를 요청 한 번으로) |
| `GET /api/sensors/{id}/readings?minutes=1~60` | 센서 하나의 그래프 데이터 + 그 타입의 임계치(기준선) |
| `GET /api/anomalies?hours=1~72` | 이상징후, 최신순 |
| `GET /api/alerts?hours=1~72` | 보낸 알림, 최신순 |
| `GET /api/thresholds` | 임계치 |
| `/healthz`, `/metrics`, `/api/docs` | 상태 확인, 요청 지표, API 문서 |

**센서 끊김 판정** (11/15 결정: 별도 알림 대신 대시보드 기능)

죽은 센서는 값이 낮아지는 게 아니라 **메시지가 오지 않는다.** 그래서 값이 아니라 마지막 수신 시각(`received_at`, 서버 기준)으로 판정한다.

| 상태 | 조건 |
|---|---|
| online | 마지막 수신 ≤ 15초 전 (5초 주기 × 3) |
| stale (지연) | ≤ 60초 전 |
| offline (응답 없음) | 60초 넘음 |
| **수집 경로 장애** | **모든 센서가 offline** → 센서 6개가 동시에 고장 날 가능성은 낮으므로 게이트웨이 · IoT Core · SQS · worker를 먼저 의심 |

- 이상징후 · 알림 테이블은 UTC 날짜로 나뉘어 있어 KST "오늘"이 UTC 이틀에 걸친다. 그래서 날짜 대신 "최근 N시간"으로 받아 걸친 날짜 파티션을 모두 조회한다.
- import할 때 AWS 연결을 만들지 않도록 앱을 팩토리(`create_app`)로 만들어, 테스트에서 가짜 DynamoDB를 넣을 수 있게 했다.

### 5.6 web (`services/web/`)

**한 화면에 모든 센서를 클릭 없이** 보여준다 (11/16 1차 화면을 피드백 받아 다시 설계).

```
┌ 제목 │ ◆ 센서 6개 중 위험 2개, 응답 지연 1개 │ 위험 2  경고 0  지연 1  응답 없음 0  정상 3 │ 5분 15분 60분 │ 2초 전 갱신 ┐
├──────┬──── 온도 °C ────┬──── 습도 % ────┬──── 전력 kW ───┬──── 이상징후 ─────┤
│ 랙   │ temp-r01-01 ◆위험│ humidity-r01-01 │ power-r01-01   │ ◆ 악화 위험 ...  │
│ r01  │ 35.1°C  [그래프] │ 48.9%  [그래프] │ 4.00kW [그래프]│ ▲ 발생 경고 ...  │
├──────┼─────────────────┼────────────────┼───────────────┤ ● 복구 ...       │
│ 랙   │ temp-r02-01     │ humidity-r02-01 │ power-r02-01   │                  │
│ r02  │ 38.5°C  [그래프] │ 51.7%  [그래프] │ 4.06kW [그래프]│ 지금 값 표로 보기 │
└──────┴─────────────────┴────────────────┴───────────────┴──────────────────┘
```

| 영역 | 내용 | API (주기) |
|---|---|---|
| 상단 바 | 한 줄 요약, 상태별 개수, 그래프 기간(모든 그래프에 적용), 갱신 시각 | sensors (3초) |
| 수집 경로 장애 띠 | 모든 센서가 60초 넘게 안 오면 확인 순서 안내 | sensors |
| 센서 격자 | 행 = 랙, 열 = 측정 종류. 칸마다 지금 값 · 상태 · 마지막 수신 + 그래프 | sensors + readings (5초, 6개 한 번에) |
| 이상징후 | 최근 24시간 발생 · 악화 · 복구, 알림 보냄 / 생략, 건수 | anomalies (10초) |

**설계 선택**
- **행 = 랙, 열 = 측정 종류인 격자.** 운영자가 "어느 랙의 무엇"을 위치로 바로 찾고, 같은 열을 위아래로 보며 랙끼리 비교한다.
- **같은 열은 같은 y축.** 열마다 축이 다르면 높이가 같아도 값이 다르다. 같은 축이라 r01과 r02 온도를 눈으로 바로 비교할 수 있다.
- **그래프 6개가 같은 시각을 함께 짚는다.** 한 그래프에 마우스를 올리면 모든 칸에 그 시각의 값이 뜬다. "temp-r01-01이 올라갈 때 전력도 올랐나"를 한 번에 본다.
- **상태를 색만으로 표시하지 않는다.** 정상 ● 원, 경고 ▲ 삼각형, 위험 ◆ 마름모, 지연 ◑ 반원, 응답 없음 ⊘ 빗금 원 + 글자. 칸 위 테두리 색과 응답 없음 칸의 빗금도 같은 뜻.
- **어두운 관제실 테마.** 벽 화면에 오래 띄워 두는 용도. 바탕은 검정이 아닌 철제 랙 같은 청회색, 데이터 선은 파랑 하나, 상태는 dataviz 상태 팔레트. 글자 대비는 본문 14:1, 보조 7.6:1, 축 5.1:1 (WCAG AA 이상), 그래프 선 색은 dataviz 검증 스크립트 통과.
- 그래프는 15초 넘게 빈 구간에서 선을 끊는다 (끊김이 그래프에도 보이게). 위험선은 값이 경고선을 넘었을 때만 그리고, 기준선 라벨이 붙으면 위아래로 벌린다.
- 1280×800 노트북부터 1920×1080 모니터까지 스크롤 없이 한 화면. 좁으면 이상징후가 아래로, 휴대폰은 랙 순서대로 한 줄씩.
- API가 실패해도 마지막 화면을 유지하고 "API 연결 실패, N초 전 값"을 보여준다 (빈 화면 · 깜빡임 없음).

| 모두 정상 (복구 후, 이상징후 이력) | 모든 센서 끊김 → 수집 경로 장애 |
|---|---|
| ![모두 정상](images/step1-recovery.png) | ![수집 경로 장애](images/step1-pipeline-down.png) |

<details>
<summary>1920×1080 화면, 모바일(390px) 화면</summary>

![1920×1080](images/step1-1920.png)

![모바일 화면](images/step1-mobile.png)

</details>

---

## 6. 신뢰성 설계: 무엇이 잘못될 수 있고 어떻게 막았나

| 상황 | 대응 | 확인 방법 |
|---|---|---|
| 같은 메시지가 두 번 옴 (MQTT QoS 1, SQS 최소 1회 전달) | 상태는 seq 조건으로 한 번만 반영, 이력은 같은 키라 한 줄 | duplicate 시나리오, 테스트 |
| 순서가 뒤바뀜 (일반 SQS 큐는 순서 보장 없음) | seq가 저장값보다 클 때만 상태 갱신, 늦은 메시지는 이력만 저장 | out_of_order 시나리오, 테스트 |
| 시뮬레이터 재시작 | seq 시작값 = 시작 시각(ms) → 항상 이전보다 큼 | 테스트 |
| 스키마 위반 | 재시도해도 같으므로 로그 + 지표 남기고 삭제 (DLQ로 보내지 않음) | invalid 시나리오, 이유별 지표 |
| JSON이 아님 | IoT Rule에서 실패 → 에러 로그, SQS까지 안 감 | invalid 시나리오 |
| DynamoDB · SNS 일시 장애 | 삭제하지 않음 → 30초 뒤 재전달 → 3번 실패 시 DLQ | 테스트 (SQS 삭제 여부) |
| 상태는 갱신됐는데 SNS 발행 실패 | 중복 방지 키를 지우고 예외 → 재전달 때 같은 msg_id로 인식해 저장된 상태로 알림 재시도 | 테스트 (SNS 1회 실패 후 재전달) |
| worker 여러 개가 같은 센서를 동시에 처리 | 중복 방지 키와 알림 수준 전환 모두 조건부 쓰기 → 한 곳만 성공 | 설계 (step3에서 KEDA 확장 시 확인) |
| 경계값에서 수준이 깜빡임 | 완화는 알리지 않음 + 같은 알림 5분 재발송 금지 | 테스트 |
| TTL 삭제 지연 (DynamoDB TTL은 즉시 지우지 않음) | 조회할 때 시각 조건으로 한 번 더 거름 | 테스트 (90분 전 데이터 제외) |
| 센서 끊김 / 수집 경로 장애 | 서버 수신 시각 기준 판정, 전체 offline이면 배너 | drop 시나리오, 화면 캡처 |

**알려진 대가**
- 늦게 온 메시지는 연속 횟수 계산에서 빠진다 (이력에는 남음). 드물게 연속 3회 판정이 한 번 어긋날 수 있다.
- 끊김은 대시보드에서만 보이고 알림은 가지 않는다. 필요해지면 주기 작업(CronJob)으로 추가한다.

---

## 7. 검증 결과

### 7.1 자동 테스트: 71개 통과

가짜 AWS(moto `mock_aws`)를 메모리에 만들어 실행하므로 아무것도 띄우지 않아도 된다.

| 테스트 | 개수 | 주요 검사 항목 |
|---|---|---|
| `simulator/tests` | 28 | 시나리오별 동작, seq 증가 · 재시작, 콘솔 명령, **생성 메시지가 실제 스키마 파일을 통과하는지(계약 테스트)** |
| `local/tests` | 8 | 브리지(`received_at`, JSON 아님 → 에러 로그), 큐 4일 · DLQ 3회, 테이블 6개 · TTL, 임계치 초기값 보존, 실제 AWS 보호 |
| `services/sensor-worker/tests` | 24 | 알림 전환 8가지 경우, 연속 3회, 악화 · 복구, 습도 하한, 중복 방지 5분, 늦은 · 중복 메시지, SNS 실패 후 재전달 복구, burst 같은 ms, SQS 삭제 · 재전달 |
| `services/dashboard-api/tests` | 11 | 끊김 판정 · 수집 경로 장애, 그래프 시간 범위, 전체 센서 그래프 한 번에, UTC 날짜 경계를 넘는 조회, 404 · 422, 지표 · CORS · API 문서 |

### 7.2 끝까지 실행 (모든 시나리오, 주기 1초)

시뮬레이터 → Mosquitto → 브리지 → SQS → worker → DynamoDB · SNS를 모두 띄우고 시나리오를 차례로 실행했다.

| 결과 | 건수 | 의미 |
|---|---:|---|
| 시뮬레이터 발행 | 272 | |
| IoT Rule(브리지)에서 실패 | 1 | invalid 중 "JSON 아님" → 에러 로그 |
| worker 정상 처리 | 260 | 상태 갱신 |
| worker 스키마 위반으로 버림 | 5 | required · const · type · maximum · pattern 각 1건 |
| worker 중복 | 4 | duplicate 시나리오 4주기 |
| worker 늦은 메시지 | 2 | out_of_order 시나리오 |
| **합계** | **272** | **유실 0** |
| 처리 실패 · DLQ | 0 · 0 | |

발송된 알림 7건 (실제 inbox에서 꺼낸 순서):

```
:red_circle: [CRIT] temp-r01-01 35.2C            ← sustained
:white_check_mark: [RESOLVED] temp-r01-01 24.5C  ← normal로 복구
:red_circle: [CRIT] humidity-r01-01 79.8%        ← sustained (습도 상한 78)
:white_check_mark: [RESOLVED] humidity-r01-01 50.2%
:warning: [WARN] temp-r02-01 31.2C               ← drift: 경고 발생
:red_circle: [CRIT] temp-r02-01 33.6C            ← drift: 위험으로 악화
:white_check_mark: [RESOLVED] temp-r02-01 25.7C
```

- spike(1회 35도)는 알림 없음 → 연속 3회 조건이 동작.
- 센서 측정 → worker 처리 완료: 264건 평균 약 0.16초. 브리지 단계까지(센서 → 수신)는 중간값 19ms.

### 7.3 API · 화면 확인

| 확인 | 결과 |
|---|---|
| `drop humidity-r02-01` 6초 뒤 | online |
| 21초 뒤 | stale (지연) |
| 시뮬레이터 종료 65초 뒤 | 6개 모두 offline, `pipeline_down: true`, 화면에 수집 경로 장애 배너 |
| sustained 후 그래프 | 35도 구간과 경고 30 · 위험 33 기준선 |
| 없는 센서 / 범위 밖 요청 | 404 / 422 |
| 화면 캡처 | 정상 · 위험 + 지연 · 악화 · 복구 · 전체 끊김 · 1280×800 · 1440×900 · 1920×1080(스크롤 없음) · 390px 모바일 |

---

## 8. 진행 중 발견한 문제와 해결

| # | 문제 | 원인 | 해결 | 배운 점 |
|---|---|---|---|---|
| 1 | 시뮬레이터 메시지가 스키마 v1과 다름 (`schema_version`, `rack-a01-temp`, `temperature`) | 11/11에 정한 스키마를 확인하지 않고 만듦 | 스키마 v1에 맞추고, **실제 스키마 파일로 검증하는 계약 테스트** 추가 | 계약은 문서가 아니라 테스트로 지켜야 다시 어긋나지 않는다 |
| 2 | "invalid는 3회 후 DLQ"로 잘못 설계 | 스키마 위반과 일시적 실패를 구분하지 않음 | 스키마 위반은 바로 삭제, DLQ는 일시적 실패만 | 재시도해서 결과가 바뀌는 실패만 재시도한다 |
| 3 | worker가 토픽과 sensor_id를 비교한다는 설계 | IoT Rule SQL이 토픽을 넘기지 않고 스키마가 추가 필드를 막음 | 형식 검증만, invalid 시나리오에서 "ID 불일치"를 "단위 불일치 · 범위 밖"으로 교체 | 설계를 실제 규칙 SQL과 대조 |
| 4 | worker 상태 저장이 모두 실패 | `unit`이 DynamoDB 예약어 | `ExpressionAttributeNames`로 별칭 (`#unit`) | moto 테스트가 실제 DynamoDB 규칙까지 잡아 줌 |
| 5 | burst 메시지 이력 약 50건 사라짐 (readings 213건) | 이력 정렬 키가 측정 시각(ms)뿐 → 같은 ms에 만든 50건이 덮어씀 | 정렬 키를 `<ms>#<seq>`로, 재실행해 91건 = 91건 확인 | 숫자를 끝까지 맞춰 봐야 보이는 버그 |
| 6 | 이상징후가 하나만 남음 (테스트) | 고정 시각에서 정렬 키가 같아 덮어씀 | 정렬 키에 seq 추가 | 위와 같은 원인, 다른 테이블 |
| 7 | out_of_order에서 다른 시나리오로 바꾸면 메시지 1건 유실 | 보류 중인 메시지를 전환 때 버림 | 전환 후 다음 주기에 보류분 발행, 테스트 추가 | |
| 8 | 테스트가 `mock_aws`에서 연결 실패 | `mock_aws`는 직접 지정한 엔드포인트를 가로채지 않음 | 리소스 생성을 함수로 분리해 엔드포인트 없이 호출 | |
| 9 | seq 재시작 테스트가 가끔 실패 | 두 카운터가 같은 ms에 생성됨 | 테스트에서 10ms 대기 (실제 재시작은 그보다 김) | |
| 10 | 화면: 그래프 맨 위 눈금 없음, 툴팁이 기준선 라벨을 가림, 첫 선택 센서가 습도 | | 눈금 단위로 범위 확장, 오른쪽 절반은 툴팁을 왼쪽에, 랙 맨 위(온도) 먼저 | 화면은 캡처해서 직접 봐야 한다 |
| 11 | 모바일에서 화면이 가로로 넘침 (데스크톱도 31px) | 그래프 처음 폭(600px)이 칸을 밀어 넓혀 실제 폭을 다시 못 잼 | 칸 `min-width: 0`, 그래프 `overflow: hidden` | |
| 12 | Claude가 Private 레포를 못 읽음 | Connectors 연결은 OAuth 승인만 하고 GitHub App은 설치하지 않음 | `github.com/apps/claude/installations/new`에서 레포에 앱 설치 | |
| 13 | 노트북에서 `no tests ran` | `git pull` 전이라 테스트 파일이 없었음 | pull 후 정상 | |
| 14 | 1차 대시보드가 보기 좋지 않고, 센서를 하나씩 눌러야 그래프가 보임 (피드백) | 랙 패널 + 선택한 센서 그래프 1개 구조 | 한 화면 격자(행 = 랙, 열 = 종류)로 다시 설계, 6개 그래프 동시 표시 · 같은 열 같은 y축 · 시각 동기화, 그래프 6개를 한 번에 주는 `GET /api/readings` 추가, 관제실 테마 | 모니터링 화면은 "한눈에 전부"가 기본 요구 |
| 15 | 다시 만든 화면: 격자가 화면 높이를 못 채움, 값 표시가 축 눈금을 가림, 넓은 범위에서 기준선 라벨(30 · 33)이 겹침 | 그래프 높이 고정, 표시 위치, 라벨 충돌 처리 없음 | 그래프가 칸 크기를 재서 채움, 값 표시를 오른쪽 위로, 라벨 간격 벌리기 | 여러 화면 크기로 캡처 |

---

## 9. 실행 방법

자세한 순서와 확인 방법 ①~⑨는 [`local/README.md`](../local/README.md).

```bash
# 터미널 1~6 (모두 iot-app에서 source .venv/bin/activate && source local/env.local.sh 후)
moto_server -p 5000                                          # 1: 로컬 AWS
python local/init_aws.py && python local/rule_bridge.py      # 2: 초기화 + IoT Rule 대체
cd services/sensor-worker && python -m app.main              # 3: worker (:8081)
cd services/dashboard-api && uvicorn app.main:app --port 8000   # 4: API
cd services/web && npm run dev                               # 5: 화면 (:5173)
cd simulator && python -m sim --publisher mqtt               # 6: 시뮬레이터
```

| 해 볼 것 (시뮬레이터 명령) | 화면 · 결과 |
|---|---|
| `set temp-r01-01 sustained` | 위험 표시, 이상징후 "발생 위험", `python local/show.py alerts`에 CRIT 알림 |
| `set temp-r02-01 drift` | 경고 → 위험 악화 |
| `set all normal` | 복구 알림 |
| `drop humidity-r02-01` | 15초 뒤 지연, 60초 뒤 응답 없음 |
| `drop all` 후 1분 | 수집 경로 장애 배너 |

테스트: `python -m pytest -q` (simulator, local/tests, services/sensor-worker, services/dashboard-api 각각, 합계 71개)

---

## 10. 커밋 이력 (step1)

| 커밋 | 시각 (KST) | 내용 |
|---|---|---|
| `d54df3e` | 11-15 23:50 | 시뮬레이터 |
| `61d2ffb` | 11-16 00:13 | 스키마 v1 정렬 + IoT Rule 브리지 · 로컬 초기화 |
| `98f6385` | 11-16 00:37 | 로컬 확인 · 테스트 방법 문서 |
| `3415b1c` | 11-16 00:51 | sensor-worker + 테이블 6개 |
| `176900d` | 11-16 01:04 | dashboard-api |
| `3e6cc24` | 11-16 01:17 | web (1차) |
| `44a753b` | 11-16 01:29 | step1 보고서 |
| (이 커밋) | 11-16 | 대시보드 다시 설계: 한 화면 격자 + `/api/readings`, 보고서 갱신 |

---

## 11. 한계와 다음 단계

### step1에서 확인하지 못한 것

| 항목 | 이유 | 확인할 단계 |
|---|---|---|
| 실제 IoT Core mTLS 연결, IoT Rule SQL | AWS 서비스는 11/19부터 사용 가능 | step3 |
| 실제 Slack(Q Developer) · 이메일 수신 | 같은 이유. 형식은 AWS 문서 기준으로 구현 | step3 |
| worker 여러 개 동시 처리 · KEDA 확장 | 로컬은 프로세스 1개 | step3 |
| DynamoDB TTL 실제 삭제 | moto는 TTL로 지우지 않음 (조회 시 시각 조건으로 대비) | step3 |

### step2에서 고려할 것 (step1을 끝낸 시점의 메모. 실제 결과는 [step2 안내서](step2-runbook.md))

- 서비스별 이미지 (dynamodb-local, ElasticMQ, moto, Mosquitto) + 직접 만든 이미지를 compose 없이 `docker run`과 사용자 정의 네트워크로 연결
- SQS(ElasticMQ)와 SNS(moto)가 다른 컨테이너가 되므로, 서비스별 엔드포인트 변수(`AWS_ENDPOINT_URL_SQS`, `_SNS`, `_DYNAMODB`)로 나누고 로컬 알림 확인 방법을 바꿔야 함
- web 컨테이너에서 `/api`를 dashboard-api 컨테이너로 프록시 (실제 step2는 node 이미지 + Vite 미리보기 서버, nginx는 step2.3)
- step2.1 ~ 2.4 (11/16 계획 개정): 비루트 실행 → 빌드 속도 → 이미지 크기 → Compose. 실행 사용자 확인 결과, 방법별 전후 빌드 시간 · 크기 비교표, 소스만 바꾼 재빌드에서 재사용된 단계, compose.yaml과 실행 결과를 남긴다 ([단계별 계획](roadmap.md))
