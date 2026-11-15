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

## 확인: 지금 돌고 있는 흐름을 눈으로 보기

시뮬레이터 · 브리지 · moto를 띄워 둔 상태에서 **네 번째 터미널**을 열어 실행한다.
흐름의 단계마다 메시지가 실제로 지나갔는지 들여다보는 명령이다.

```
시뮬레이터 → [Mosquitto] → 브리지 → [SQS 큐]
                ④                     ① ②
                           ③ 브리지가 거른 것
```

```bash
cd ~/iot-cloud/iot-app && source .venv/bin/activate
source local/env.local.sh
```

### ① 큐에 몇 건 쌓였나

```bash
python local/sqs_tool.py stats
```
```
iot-ingest-queue     대기    120  처리중    0
iot-ingest-dlq       대기      0  처리중    0
```
아직 메시지를 가져가는 worker가 없으므로 "대기"가 5초마다 6씩(센서 6개) 늘면 정상이다. 몇 초 간격으로 두세 번 실행해 본다.
DLQ는 0이어야 한다 (일시적 처리 실패가 3번 반복될 때만 쌓임).

### ② 큐에 들어간 메시지 내용 보기

```bash
python local/sqs_tool.py drain -n 5
```
5건을 꺼내 출력하고 큐에서 지운다 (나중에 worker가 할 일을 잠깐 대신함).
시뮬레이터가 보낸 원본 끝에 `"received_at": 1794...`(Unix ms)이 붙어 있으면 브리지가 IoT Rule 역할을 제대로 한 것이다.
센서→수신 지연 = `received_at - ts`.

주의: `drain`은 받자마자 삭제한다. 받기만 하고 지우지 않으면 받은 횟수가 쌓여 3번째에 DLQ로 가기 때문에 '훔쳐보기' 기능은 없다.

### ③ 브리지가 SQS로 보내지 않은 메시지 보기

```bash
cat out/iot-rule-errors.jsonl
```
평소에는 파일이 없다. 시뮬레이터 터미널에서 `set power-r01-01 invalid`를 입력하고 30초쯤 뒤에 보면 `JSONParseError` 줄이 생긴다.
"JSON 아님" 메시지가 IoT Rule에서 걸렸다는 뜻이다 (실제 AWS에서는 CloudWatch Logs `iot-rule-errors`로 감).
나머지 invalid 메시지(seq 누락, 단위 불일치 등)는 JSON이므로 SQS로 가고, worker가 스키마 검증으로 거른다.
확인 후 `set power-r01-01 normal`로 되돌린다.

### ④ 브로커에 들어오는 원본 보기

```bash
mosquitto_sub -t 'sensors/+/telemetry' -v
```
시뮬레이터가 보낸 메시지가 브로커를 지나가는 모습이 실시간으로 보인다. 브리지를 거치기 전이라 `received_at`이 없다. Ctrl+C로 종료.

## 테스트: 코드가 맞는지 자동으로 검사하기

아무것도 띄워 두지 않아도 된다. 메모리 안에 가짜 AWS(moto `mock_aws`)를 만들어 코드를 검사한다.

```bash
python -m pytest -q local/tests        # 7 passed
cd simulator && python -m pytest -q    # 27 passed
```

| 테스트 | 검사하는 것 |
|---|---|
| `local/tests` | JSON이면 `received_at`이 붙어 SQS로 가는지, JSON이 아니면 에러 로그로 가는지, 큐가 4일 보관 · DLQ 3회로 만들어지는지, `AWS_ENDPOINT_URL` 없이 실행하면 거부하는지 |
| `simulator/tests` | 시나리오별 동작, seq 증가, 콘솔 명령, 생성 메시지가 `schema/telemetry.v1.json`을 통과하는지(계약 테스트) |

## 확인 vs 테스트

| | 확인 | 테스트 |
|---|---|---|
| 언제 | 실제로 띄워 놓고 | 코드를 고친 뒤 |
| 무엇을 | 흐름이 끝까지 이어졌나 | 고치다가 망가뜨린 게 없나 |
| 준비 | moto · Mosquitto · 브리지 · 시뮬레이터 실행 중 | 없음 |
