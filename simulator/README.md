# sensor-simulator

가상 IoT 센서(랙 2개 × 온도 · 습도 · 전력 = 6개)의 값을 만들어 MQTT로 발행한다.
디바이스(게이트웨이) 역할이라 클러스터 밖, 노트북에서 실행한다.
설계: 프로젝트 문서 `simulator-design.md`

## 설치

```bash
cd simulator
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt -r requirements-dev.txt
```

## 실행

```bash
# 터미널 출력 (브로커 없이 확인)
python -m sim

# 로컬 MQTT 브로커 (step1: Mosquitto, 평문 1883)
sudo apt install -y mosquitto mosquitto-clients
mosquitto_sub -t 'sensors/+/telemetry' -v          # 다른 터미널에서 구독 확인
python -m sim --publisher mqtt

# AWS IoT Core (step3~4: mTLS 8883)
export SIM_MQTT_HOST=<xxxx>-ats.iot.ap-northeast-2.amazonaws.com
export SIM_MQTT_CA=certs/AmazonRootCA1.pem
export SIM_MQTT_CERT=certs/device.pem.crt
export SIM_MQTT_KEY=certs/private.pem.key
python -m sim --publisher mqtt

# 파일로 저장 (worker 테스트 입력용 JSONL)
python -m sim --publisher file --out out/messages.jsonl
```

| 옵션 | 설명 |
|---|---|
| `--publisher stdout\|file\|mqtt` | 발행 대상 (기본 stdout) |
| `--interval 1` | 발행 주기(초), 설정 파일 값 덮어쓰기 |
| `--set temp-r01-01=drift` | 시작 시나리오 (여러 번, `all` 가능) |
| `--duration 60` | 이 시간만 실행 |
| `--no-console` | 터미널 명령 입력 끄기 |
| `--seed 1` | 난수 고정 (재현용) |

| 환경 변수 | 기본값 | 설명 |
|---|---|---|
| `SIM_MQTT_HOST` | `localhost` | 브로커 / IoT Core 엔드포인트 |
| `SIM_MQTT_PORT` | 인증서 있으면 8883, 없으면 1883 | |
| `SIM_MQTT_CLIENT_ID` | `iot-sensor-sim` | IoT 정책의 client ID와 일치해야 함 |
| `SIM_MQTT_CA` / `_CERT` / `_KEY` | 없음 | 셋 다 주면 mTLS, 셋 다 비우면 평문 |

## 실행 중 명령

```
set <sensor_id|all> <scenario>   시나리오 전환
drop <sensor_id|all>             발행 중지 (센서 끊김)
resume <sensor_id|all>           발행 재개
list | scenarios | help | quit
```

| 시나리오 | 동작 | 검증 대상 |
|---|---|---|
| normal | 정상 범위 랜덤 워크 | 기본 흐름 |
| spike | 1회 임계 초과 후 자동 normal | 연속 N회에 안 걸리는지 |
| sustained | 계속 임계 초과 | 알림, 중복 방지 |
| drift | 매 주기 상승 | 데모 경보 |
| invalid | seq 누락 → 단위 불일치 → 값 타입 → 범위 밖 → ts 형식 → JSON 아님 (반복) | JSON 아님은 IoT Rule 에러, 나머지는 worker 검증 → 로그 + 삭제 |
| duplicate | 같은 seq 2번 | seq 조건부 쓰기 |
| out_of_order | 2건씩 순서 뒤집기 | seq 조건부 쓰기 |
| burst | 주기당 `burst_per_tick`건 | 처리량, KEDA |

이상값 크기는 `config/sensors.yaml`의 `anomaly`. `iot_thresholds` 임계치를 바꾸면 같이 맞춘다.

## 메시지

형식은 `../schema/telemetry.v1.json` (스키마 v1). 테스트가 이 파일로 생성 메시지를 검증한다.
토픽 `sensors/<sensor_id>/telemetry`, QoS 1. `received_at`은 IoT Rule(로컬은 브리지)이 붙인다.

```json
{"v":1,"msg_id":"3f2b8c1e-5d4a-4e7b-9c21-7d4e5f6a8b90","sensor_id":"temp-r01-01","type":"temp","value":24.7,"unit":"C","ts":"2026-11-19T05:12:30.123Z","seq":1763529150123}
```

`seq`는 부팅 시각(epoch ms)에서 시작해 센서별로 1씩 증가 → 재시작해도 이전 값보다 커서 worker가 버리지 않는다.

## 테스트

```bash
python -m pytest -q
```

## 시나리오 자동 검증

`docs/test-scenarios.md`의 TC-01 ~ TC-16을 차례로 실행하고 PASS/FAIL을 찍는다. 센서 역할을 직접 하므로 **시뮬레이터를 끈 상태**에서 실행한다 (같은 MQTT client ID).
확인은 dashboard-api 응답만 보므로 step1 · step2 · AWS에서 같은 명령, 같은 기준으로 쓴다.

```bash
python -m sim.verify                 # 전체 (약 4분)
python -m sim.verify --only TC-07 TC-08
```

| 환경 변수 | 기본값 |
|---|---|
| `DASHBOARD_API_URL` | `http://localhost:8000` |
| `SIM_MQTT_*` | 시뮬레이터와 같음 |
