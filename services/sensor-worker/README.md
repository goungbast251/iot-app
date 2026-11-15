# sensor-worker

SQS `iot-ingest-queue`에서 센서 메시지를 받아 검증 · 저장 · 임계치 감지 · 알림을 한다.
상태는 모두 DynamoDB에 두고 worker는 상태를 갖지 않는다 → 여러 개를 띄워도(KEDA 확장) 조건부 쓰기로 안전하다.

## 메시지 하나 처리 순서

```
SQS 수신
 → ① 스키마 검증 (schema/telemetry.v1.json) ── 위반 → 로그 + invalid_messages_total + 삭제 (재시도 X)
 → ② 이력 저장 (iot_sensor_readings, 늦은 · 중복 메시지도 저장)
 → ③ 임계치로 수준 판정: ok / warn / crit (iot_thresholds, 60초마다 다시 읽음)
 → ④ 상태 갱신 (iot_sensor_state, seq가 더 클 때만)
       └ 조건 실패 + 다른 msg_id = 늦은 메시지 → 끝
       └ 조건 실패 + 같은 msg_id = 재전달/duplicate → 저장된 상태로 ⑤ 다시 판단
 → ⑤ 알림 수준 전환: 연속 3회 → opened, 더 심해짐 → escalated, 정상 → resolved
 → ⑥ 중복 방지(iot_alert_dedup, 5분) 통과 시 SNS 발행 → 이상징후(iot_anomalies) · 알림 이력(iot_alert_history)
 → SQS에서 삭제
 (DynamoDB · SNS 오류 → 삭제 안 함 → SQS 재전달 → 3번 실패 시 iot-ingest-dlq)
```

- crit → warn(완화)은 알리지 않는다 (깜빡임 방지). 정상으로 돌아오면 resolved 알림.
- SNS 발행이 실패하면 dedup 키를 지우고 예외 → 재전달 때 같은 msg_id로 들어와 알림을 다시 시도한다.

## 테이블

| 테이블 | 파티션 키 | 정렬 키 | 내용 |
|---|---|---|---|
| `iot_thresholds` | `sensor_type` | | warn/crit 상·하한, `consecutive_n`, `dedup_seconds` |
| `iot_sensor_state` | `sensor_id` | | `last_seq`, `last_msg_id`, `last_value`, `last_ts`, `last_seen`(=received_at), `level`, `alert_level`, `breach_count` |
| `iot_sensor_readings` | `sensor_id` | `sk` = `<ts_ms 13자리>#<seq>` | 측정값, TTL `expires_at` = 수신 + 1시간 |
| `iot_anomalies` | `day` (UTC) | `sk` = `<at_ms>#<sensor_id>#<seq>` | opened / escalated / resolved, `notified` |
| `iot_alert_dedup` | `alert_key` = `<sensor_id>#<crit\|warn\|resolved>` | | TTL `expires_at` |
| `iot_alert_history` | `day` (UTC) | `sk` | 보낸 알림, `sns_message_id` |

임계치 초기값: [`thresholds.json`](thresholds.json)

| 타입 | warn | crit |
|---|---|---|
| temp (°C) | ≥ 30 | ≥ 33 |
| humidity (%) | ≤ 30 또는 ≥ 70 | ≤ 20 또는 ≥ 78 |
| power (kW) | ≥ 6 | ≥ 7 |

연속 3회, 같은 센서 · 수준 알림 재발송 금지 5분.

## 알림 형식

SNS `MessageStructure=json` 하나에 받는 곳별 본문:
- `default` → Amazon Q Developer in chat applications 사용자 정의 알림(`version 1.0`, `source custom`, `content.title/description`) → Slack
- `email` → 한국어 문장. 제목 `[IoT CRIT] temp-r01-01 35.2C`

## 환경 변수

| 변수 | 기본값 | 설명 |
|---|---|---|
| `ALERT_TOPIC_ARN` | (필수) | SNS 토픽 ARN |
| `INGEST_QUEUE_NAME` / `INGEST_QUEUE_URL` | `iot-ingest-queue` | URL을 주면 이름 조회를 건너뜀 |
| `TABLE_PREFIX` | `iot_` | |
| `SCHEMA_PATH` | 레포의 `schema/telemetry.v1.json` | 컨테이너에서는 지정 |
| `WORKER_HTTP_PORT` | `8080` | `/healthz`, `/metrics` |
| `THRESHOLD_REFRESH_SECONDS` | `60` | |
| `SQS_MAX_MESSAGES` / `SQS_WAIT_SECONDS` | `10` / `20` | long polling |
| `AWS_ENDPOINT_URL` | 없음 | 로컬(moto)일 때만. 실제 AWS에서는 비움 |
| `LOG_LEVEL` | `INFO` | |

## 실행 · 테스트

```bash
# 로컬 전체 실행은 ../../local/README.md
cd services/sensor-worker
python -m app.main
python -m pytest -q        # moto로 가짜 AWS를 만들어 검사, 24 passed
```
