# local: step1 로컬 실행 환경 (컨테이너 없이)

> 처음부터 혼자 따라 하려면 [docs/step1-runbook.md](../docs/step1-runbook.md)를 본다 (설치 → 실행 → 시나리오 확인 → 문제 해결).

AWS 서비스와 IoT Rule을 로컬에서 대신한다. 실제 AWS(step3~4)에서는 이 폴더를 쓰지 않는다.

| 실제 AWS | step1 로컬 대체 |
|---|---|
| IoT Core (MQTT 브로커) | Mosquitto (`localhost:1883`, 평문) |
| IoT Rule `iot_ingest_to_sqs` | `rule_bridge.py` |
| IoT Rule 에러 액션 → CloudWatch Logs | `out/iot-rule-errors.jsonl` |
| SQS · SNS · DynamoDB | moto 서버 (`localhost:5000`) |
| SNS → Slack(Q Developer) · 이메일 | SNS → `iot-alert-inbox` 큐 (로컬 전용) |

앱 코드는 boto3 표준 환경 변수 `AWS_ENDPOINT_URL`만 보고 대상을 바꾼다. 실제 AWS에서는 이 값을 비우면 된다.

```
시뮬레이터 → [Mosquitto] → 브리지 → [SQS iot-ingest-queue] → sensor-worker → [DynamoDB 테이블 6개] ← dashboard-api (:8000) ← web (:5173)
                                 ↘ 규칙 에러 로그                              ↘ [SNS] → [iot-alert-inbox]
```

## 처음 한 번

```bash
sudo apt install -y mosquitto mosquitto-clients
cd ~/iot-cloud/iot-app
python3 -m venv .venv && source .venv/bin/activate
pip install -r local/requirements.txt \
            -r simulator/requirements.txt -r simulator/requirements-dev.txt \
            -r services/sensor-worker/requirements.txt -r services/sensor-worker/requirements-dev.txt \
            -r services/dashboard-api/requirements.txt -r services/dashboard-api/requirements-dev.txt
```

web을 띄우려면 Node.js 22가 필요하다 (설치: [services/web/README.md](../services/web/README.md#nodejs-설치-wsl-처음-한-번)), 그다음 `cd services/web && npm install`.

Mosquitto는 설치하면 서비스로 자동 실행된다 (`systemctl status mosquitto`). WSL에서 안 떠 있으면 `sudo service mosquitto start`.

## 실행 (터미널 6개, 모두 `iot-app`에서 `source .venv/bin/activate && source local/env.local.sh` 후)

```bash
# 터미널 1: moto 서버 (메모리 저장 → 재시작하면 큐 · 테이블이 사라짐)
moto_server -p 5000

# 터미널 2: 큐 · 토픽 · 테이블 · 임계치 생성 후 브리지
python local/init_aws.py          # moto를 재시작했으면 다시 실행
python local/rule_bridge.py

# 터미널 3: sensor-worker (HTTP :8081 /healthz, /metrics)
cd services/sensor-worker && python -m app.main

# 터미널 4: dashboard-api (http://localhost:8000/api/docs)
cd services/dashboard-api && uvicorn app.main:app --port 8000

# 터미널 5: web (http://localhost:5173 브라우저로 열기)
cd services/web && npm run dev

# 터미널 6: 시뮬레이터 (실행 중 set/drop/list 명령 입력)
cd simulator && python -m sim --publisher mqtt
```

빨리 확인하려면 시뮬레이터를 `--interval 1`로 띄운다. 연속 3회 판정이 3초 만에 난다 (기본 5초 주기면 15초).

## 확인: 지금 돌고 있는 흐름을 눈으로 보기

일곱 번째 터미널에서 `source .venv/bin/activate && source local/env.local.sh` 후 실행한다.
흐름의 단계마다 메시지가 실제로 지나갔는지 들여다보는 명령이다.

```
시뮬레이터 → [Mosquitto] → 브리지 → [SQS] → worker → [DynamoDB]  → [SNS] → [alert-inbox]
                 ⑥                     ①               ② ④           ③
                           ⑤ 브리지가 거른 것
```

### ① 큐가 밀리지 않나

```bash
python local/sqs_tool.py stats
```
worker가 받자마자 처리하므로 "대기"가 0 근처에 머물면 정상이다. 숫자가 계속 늘면 worker가 멈췄거나 느린 것이다.
DLQ는 0이어야 한다 (DynamoDB · SNS 오류 같은 일시적 실패가 3번 반복될 때만 쌓임. 스키마 위반은 DLQ로 가지 않고 worker가 버림).

### ② 센서별 현재 상태

```bash
python local/show.py state
```
```
sensor                 값 수준  알림  연속  마지막 수신
temp-r01-01         35.2C crit  crit     5         1초 전
humidity-r01-01     50.1% ok    ok       0         1초 전
```
`수준`은 지금 값의 판정, `알림`은 현재 걸려 있는 알림 수준, `연속`은 연속으로 넘은 횟수다.
시뮬레이터에서 `drop <센서>`를 하면 그 센서의 `마지막 수신`이 계속 늘어난다 (대시보드의 끊김 판정이 이 값을 쓴다).

### ③ 보낸 알림 (Slack · 이메일 대신)

```bash
python local/show.py alerts
```
```
:red_circle: [CRIT] temp-r01-01 35.2C
    랙 r01 온도 센서(temp-r01-01)가 35.2C로 위험 기준(33C)을 3회 연속 넘었습니다.
```
시뮬레이터에서 `set temp-r01-01 sustained` → 몇 초 뒤 → `set temp-r01-01 normal` 하면 CRIT와 RESOLVED 알림이 하나씩 온다.
꺼낸 알림은 지워진다.

### ④ 오늘 이상징후 기록

```bash
python local/show.py anomalies
```
opened(발생) · escalated(악화) · resolved(복구)가 시각순으로 나온다. 5분 안에 같은 알림이 반복되면 기록은 남고 `알림=생략(중복 방지)`로 표시된다.

### ⑤ 브리지가 SQS로 보내지 않은 메시지

```bash
cat out/iot-rule-errors.jsonl
```
평소에는 파일이 없다. 시뮬레이터에서 `set power-r01-01 invalid` 후 30초쯤 뒤에 보면 `JSONParseError` 줄이 생긴다.
"JSON 아님" 메시지가 IoT Rule에서 걸렸다는 뜻이다 (실제 AWS에서는 CloudWatch Logs `iot-rule-errors`).
나머지 invalid 메시지(seq 누락, 단위 불일치 등)는 SQS로 가고, worker가 스키마 검증으로 버린다 → ⑦의 `invalid_messages_total`.

### ⑥ 브로커에 들어오는 원본

```bash
mosquitto_sub -t 'sensors/+/telemetry' -v
```
브리지를 거치기 전이라 `received_at`이 없다. Ctrl+C로 종료.

### ⑦ worker 지표

```bash
curl -s localhost:8081/healthz                                   # ok
curl -s localhost:8081/metrics | grep -E '^(sensor_worker|invalid)'
```
| 지표 | 뜻 |
|---|---|
| `sensor_worker_messages_total{result=processed}` | 상태를 갱신한 정상 메시지 |
| `…{result=stale}` | 늦게 온 메시지 (seq가 작음) → 상태는 그대로, 이력만 저장 |
| `…{result=duplicate}` | 같은 msg_id가 다시 옴 (duplicate 시나리오, SQS 재전달) |
| `invalid_messages_total{reason=…}` | 스키마 위반으로 버린 메시지 (required, const, type, maximum, pattern) |
| `sensor_worker_alerts_total` | 알림 이벤트 수 (event, level, notified) |
| `sensor_worker_failures_total` | 일시적 실패 → SQS 재전달 대상. 0이 정상 |
| `sensor_worker_end_to_end_seconds` | 센서 측정 → worker 처리 완료까지 걸린 시간 |

### ⑧ dashboard-api (대시보드가 보는 데이터)

브라우저로 http://localhost:8000/api/docs 를 열면 API를 눌러 볼 수 있다. 터미널에서는:

```bash
curl -s localhost:8000/api/sensors | python -m json.tool          # 현재 상태 + 끊김 판정
curl -s "localhost:8000/api/sensors/temp-r01-01/readings?minutes=5" | python -m json.tool
curl -s localhost:8000/api/anomalies | python -m json.tool
```

끊김 판정 확인: 시뮬레이터에서 `drop humidity-r02-01` → 15초 뒤 `connection: "stale"`, 60초 뒤 `"offline"`.
시뮬레이터를 끄고 1분 지나면 6개 모두 offline → `summary.pipeline_down: true` (수집 경로 장애).

### ⑨ 대시보드 화면

http://localhost:5173 을 브라우저로 연다. 시뮬레이터에서 아래를 차례로 해 보면 화면이 바뀌는 것을 볼 수 있다.

| 시뮬레이터 명령 | 화면 |
|---|---|
| `set temp-r01-01 sustained` | 랙 r01 · 온도 칸이 위험 ◆ (빨간 위 테두리), 3초 뒤 이상징후에 "발생 위험" |
| `set temp-r02-01 drift` | 온도 열 그래프에 위험선이 나타나고, 이상징후에 "발생 경고" → "악화 위험" |
| `set all normal` | 모두 정상 ●, 이상징후에 "복구" |
| `drop humidity-r02-01` | 15초 뒤 "마지막 수신 N초 전" ◑, 60초 뒤 응답 없음 ⊘ (칸에 빗금), 그래프 선이 끊김 |
| `drop all` 후 1분 | 맨 위에 수집 경로 장애 띠 |

그래프 하나에 마우스를 올리면 6개 그래프가 같은 시각을 짚고, 칸마다 그 시각의 값이 뜬다.

### worker 없이 큐 내용 보기

```bash
python local/sqs_tool.py drain -n 5
```
worker를 끈 상태에서만 쓴다 (켜 두면 worker와 메시지를 나눠 가져감). 꺼낸 메시지는 지워진다.
받기만 하고 지우지 않으면 받은 횟수가 쌓여 3번째에 DLQ로 가기 때문에 '훔쳐보기' 기능은 없다.

## 테스트: 코드가 맞는지 자동으로 검사하기

아무것도 띄워 두지 않아도 된다. 메모리 안에 가짜 AWS(moto `mock_aws`)를 만들어 코드를 검사한다.

```bash
python -m pytest -q local/tests                              # 8 passed
(cd simulator && python -m pytest -q)                        # 27 passed
(cd services/sensor-worker && python -m pytest -q)           # 24 passed
(cd services/dashboard-api && python -m pytest -q)           # 11 passed
```

| 테스트 | 검사하는 것 |
|---|---|
| `local/tests` | 브리지(JSON이면 `received_at` 붙여 SQS, 아니면 에러 로그), 큐 4일 · DLQ 3회, 테이블 6개 · TTL, 임계치 초기값을 덮어쓰지 않는지 |
| `simulator/tests` | 시나리오별 동작, seq 증가, 콘솔 명령, 생성 메시지가 `schema/telemetry.v1.json`을 통과하는지(계약 테스트) |
| `services/sensor-worker/tests` | 알림 판정(연속 3회, 악화, 복구), 중복 방지 5분, 늦은 · 중복 메시지, SNS 실패 후 재전달 복구, 스키마 위반 버림, SQS 삭제 · 재전달 |
| `services/dashboard-api/tests` | 끊김 판정(online · stale · offline · 수집 경로 장애), 그래프 시간 범위, UTC 날짜 경계를 넘는 이상징후 조회, 404 · 422, 지표 · CORS |

## 확인 vs 테스트

| | 확인 | 테스트 |
|---|---|---|
| 언제 | 실제로 띄워 놓고 | 코드를 고친 뒤 |
| 무엇을 | 흐름이 끝까지 이어졌나 | 고치다가 망가뜨린 게 없나 |
| 준비 | moto · Mosquitto · 브리지 · worker · api · web · 시뮬레이터 실행 중 | 없음 |
