# local: step1 로컬 실행 환경 (컨테이너 없이)

AWS 서비스와 IoT Rule을 로컬에서 대신한다. 실제 AWS(step3~4)에서는 이 폴더를 쓰지 않는다.

| 실제 AWS | step1 로컬 대체 |
|---|---|
| IoT Core (MQTT 브로커) | Mosquitto (`localhost:1883`, 평문) |
| IoT Rule `iot_ingest_to_sqs` | `rule_bridge.py` |
| IoT Rule 에러 액션 → CloudWatch Logs | `out/iot-rule-errors.jsonl` |
| SQS · SNS (· DynamoDB) | moto 서버 (`localhost:5000`) |

앱 코드는 boto3 표준 환경 변수 `AWS_ENDPOINT_URL`만 보고 대상을 바꾼다. 실제 AWS에서는 이 값을 비우면 된다.

## 처음 한 번

```bash
sudo apt install -y mosquitto mosquitto-clients
cd ~/iot-cloud/iot-app
python3 -m venv .venv && source .venv/bin/activate
pip install -r local/requirements.txt -r simulator/requirements.txt -r simulator/requirements-dev.txt
```

Mosquitto는 설치하면 서비스로 자동 실행된다 (`systemctl status mosquitto`). WSL에서 안 떠 있으면 `sudo service mosquitto start`.

## 실행 (터미널 3개, 모두 `iot-app`에서 `source .venv/bin/activate` 후)

```bash
# 터미널 1: moto 서버 (메모리 저장 → 재시작하면 큐가 사라짐)
moto_server -p 5000

# 터미널 2: 큐 · 토픽 생성 후 브리지
source local/env.local.sh
python local/init_aws.py          # moto를 재시작했으면 다시 실행
python local/rule_bridge.py

# 터미널 3: 시뮬레이터
source local/env.local.sh
cd simulator && python -m sim --publisher mqtt
```

## 확인

```bash
source local/env.local.sh
python local/sqs_tool.py stats       # 큐 · DLQ 메시지 수
python local/sqs_tool.py drain -n 5  # 5건 받아서 출력하고 삭제 (worker 대신)
cat out/iot-rule-errors.jsonl        # JSON이 아닌 메시지 (invalid 시나리오)
mosquitto_sub -t 'sensors/+/telemetry' -v   # 브로커에 들어오는 원본
```

SQS 메시지는 원본에 `received_at`(Unix ms)이 붙은 형태다. 센서→수신 지연 = `received_at - ts`.

주의: `drain`은 받자마자 삭제한다. 받기만 하고 지우지 않으면 받은 횟수가 쌓여 3번째에 DLQ로 간다.

## 테스트

```bash
python -m pytest -q local/tests
```
