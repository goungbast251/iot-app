# 센서 메시지 스키마 v1

스키마 파일: `telemetry.v1.json` (JSON Schema 2020-12). 시뮬레이터와 sensor-worker가 같은 파일을 사용.

## 필드
| 필드 | 형식 | 설명 |
|---|---|---|
| `v` | 1 | 스키마 버전 |
| `msg_id` | UUID v4 | 메시지 고유 ID |
| `sensor_id` | `<유형>-r<랙 2자리>-<번호 2자리>` | 예: `temp-r01-01`. MQTT 토픽에도 사용 |
| `type` | temp, humidity, power, vibration, leak | |
| `value` | 숫자 | leak은 0(정상) / 1(누수) |
| `unit` | 유형별 고정 | temp `C`, humidity `%`, power `kW`, vibration `mm/s`, leak `bool` |
| `ts` | UTC, 밀리초, `Z` | 측정 시각. 예: `2026-11-13T05:00:00.123Z` |
| `seq` | 정수 | 센서별 1씩 증가. 시작값 = 시뮬레이터 시작 시각(Unix ms) → 재시작해도 항상 커짐 |
| `received_at` | 정수(Unix ms) | IoT Rule이 붙임. 센서는 보내지 않음 |

## 전송 경로
- MQTT 토픽: `sensors/<sensor_id>/telemetry`
- IoT Rule `iot_ingest_to_sqs`: `SELECT *, timestamp() AS received_at FROM 'sensors/+/telemetry'`
- 센서→수신 지연 = `received_at - ts`

## 검증 규칙 (sensor-worker)
- 스키마 위반(필드 누락, 단위 불일치, 범위 밖) → 재시도해도 같으므로 로그 + 지표(`invalid_messages_total`) 남기고 메시지 삭제
- 일시적 처리 실패(DynamoDB 오류 등) → 삭제하지 않음 → SQS 재전달, 3번 실패 시 `iot-ingest-dlq`
- `seq`가 `iot_sensor_state`에 저장된 값 이하 → 늦은·중복 메시지로 보고 상태·카운터 갱신 안 함 (이력은 저장)
- 경고·위험 임계치는 스키마가 아니라 `iot_thresholds` 테이블 기준
