# step3.5 따라 하기: AWS 서비스 준비 (SQS · SNS · DynamoDB · IoT Core · IAM)

step1 ~ 2.4에서 로컬 대체물(moto · Mosquitto · rule_bridge)로 돌리던 것을 **실제 AWS 서비스**로 만든다. 클러스터는 이번 단계에서 건드리지 않는다. 앱 배포는 3.6이고, 여기서는 앱이 붙을 **AWS 쪽 자리**와 **앱별 최소 권한 자격 증명**을 준비한다.

| 이번에 하는 것 | 결과 |
| --- | --- |
| `create-resources.sh` 한 번 실행 | SQS 2 · SNS 1 · DynamoDB 6 · 로그 그룹 1 · IoT 규칙 1 · IoT 정책 · 장치 인증서 · IAM 역할 1 · IAM 사용자 2 |
| SNS 이메일 구독 확인 | 테스트 알림이 메일로 옴 |
| 만든 것 확인 | 큐 설정 · TTL · 임계치 초기값 · 규칙 SQL |
| **WSL simulator → IoT Core → SQS** | 30초 발행한 메시지가 큐에 도착 (`received_at` 붙음) |
| 막혀야 할 것이 막히는지 | 다른 client ID 연결 거부, JSON이 아닌 메시지는 큐에 안 들어감, 앱 키로 허락 안 한 호출 거부 |
| 큐 비우기 | 3.6 전까지 메시지를 쌓아 두지 않음 |

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. 이번 단계는 **모두 WSL**에서 실행한다 (노드에 SSH 하지 않음).
- 상자마다 **"이렇게 보이면 성공"** 출력이 있다. 다르면 10. 문제 해결에서 같은 증상을 찾는다.
- **AWS 리소스를 만든다.** 대부분 쓴 만큼만 과금되고(요청 · 메시지 · 저장량), 켜 둔다고 시간당 요금이 붙는 것은 없다. 지우는 것은 3.14(`delete-resources.sh`).

> **이 문서의 출력은 아직 실제 결과가 아니다.** 스크립트는 AWS 흉내 서버(moto)에서 만들기 → 다시 만들기 → 지우기까지 확인했다. 실제 AWS에서 실행한 뒤 화면 그림과 함께 바꿔 넣는다.<br />
> 계정 ID(`111122223333`) · 엔드포인트(`xxxxxxxxxxxxxx-ats`) · 인증서 ID · 키 ID는 내 화면과 다르다. **굵은 글자**가 같으면 성공이다.<br />
> 화면 그림을 노션에 올릴 때 **액세스 키 · 계정 ID · 이메일은 가린다.**

---

## 목차

- 0. 시작 전에
- 1. 왜 하나 (로컬 대체물 → 실제 AWS)
- 2. 만들 것과 권한 설계
- 3. 만들기
- 4. SNS 이메일 구독 확인
- 5. 만든 것 확인
- 6. WSL simulator → IoT Core → SQS
- 7. 막혀야 할 것이 막히는지
- 8. 앱용 IAM 사용자 권한 확인
- 9. 큐 비우기 · 다음 단계로 넘기는 것
- 10. 문제 해결
- 11. 결과 요약

---

## 0. 시작 전에

| 항목 | 확인 (WSL) | 이렇게 나오면 됨 |
| --- | --- | --- |
| AWS CLI 관리자 자격 | `aws sts get-caller-identity --query Arn --output text` | 3.0에서 EC2를 만든 그 사용자 ARN |
| 리전 | `aws configure get region` | `ap-northeast-2` (비어 있어도 스크립트가 `ap-northeast-2`로 정함) |
| 로컬 설정이 꺼져 있는지 | `echo "${AWS_ENDPOINT_URL:-비어 있음}"` | **`비어 있음`** (step1의 `local/env.local.sh`를 읽은 터미널이면 새 터미널을 연다) |
| 최신 코드 | `cd ~/iot-cloud/iot-app && git pull && ls infra/step3/aws infra/step3/aws/iam` | `create-resources.sh  delete-resources.sh  env.sh  iam  seed-thresholds.py` · json 5개 |
| Python 환경 | `cd ~/iot-cloud/iot-app && .venv/bin/python -c "import boto3, paho.mqtt; print('ok')"` | `ok` (step1에서 만든 `.venv`) |
| 알림 받을 이메일 | | 스크립트 인수로 준다 |

> 클러스터(EC2)는 **꺼져 있어도 된다.** 이번 단계는 AWS 서비스와 WSL만 쓴다.

---

## 1. 왜 하나 (로컬 대체물 → 실제 AWS)

```txt
[WSL simulator] ─MQTT/mTLS 8883─▶ [IoT Core] ─규칙 iot_ingest_to_sqs─▶ [SQS iot-ingest-queue] ─▶ (3.6) sensor-worker
   센서 6개, 5초마다              인증서 + 정책       SELECT *, timestamp() AS received_at      3번 실패 → iot-ingest-dlq
                                                        └ 에러 → CloudWatch Logs iot-rule-errors
                                             (3.6) sensor-worker ─▶ DynamoDB 6개 · SNS iot-alert-topic ─▶ 이메일
                                             (3.6) dashboard-api ─▶ DynamoDB (읽기만)
```

| 역할 | step1 ~ 2.4 (로컬) | step3 (실제 AWS) |
| --- | --- | --- |
| 센서 → 수신 | Mosquitto 평문 1883 | **IoT Core** mTLS 8883 (장치 인증서 + IoT 정책) |
| 수신 → 대기 줄 | `local/rule_bridge.py` | **IoT Rule** `iot_ingest_to_sqs` (같은 SQL) |
| 규칙 에러 기록 | `out/iot-rule-errors.jsonl` | **CloudWatch Logs** `iot-rule-errors` |
| 대기 줄 | moto / ElasticMQ | **SQS** `iot-ingest-queue` + DLQ |
| 저장 | moto / DynamoDB Local | **DynamoDB** 테이블 6개 |
| 알림 | moto SNS → 로컬 알림함 큐 | **SNS** `iot-alert-topic` → **이메일** |
| 앱 자격 증명 | `test` / `test` | 앱마다 **IAM 사용자 키** (3.6에서 Secret으로) |
| 주소 | `AWS_ENDPOINT_URL=http://...` | **없음** (boto3가 리전으로 실제 주소를 찾음) |

**앱 코드는 그대로다.** 큐 · 토픽 · 테이블 이름을 코드 기본값과 같게 만들었으므로, 3.6에서 ConfigMap에 넣을 것은 리전 · 토픽 ARN 정도다.

---

## 2. 만들 것과 권한 설계

### 2.1 리소스

| 종류 | 이름 | 설정 | 이유 |
| --- | --- | --- | --- |
| SQS | `iot-ingest-queue` | 보관 4일, 처리 중 숨김 30초, **3번 받고도 안 지워지면 DLQ** | worker가 처리하다 죽으면 30초 뒤 다시 보임. 계속 실패하는 메시지는 DLQ로 빼서 큐를 막지 않게 |
| SQS | `iot-ingest-dlq` | 보관 14일 | 실패 메시지를 오래 남겨 원인 조사 |
| SNS | `iot-alert-topic` + 이메일 구독 | | 알림 (Slack은 step4) |
| DynamoDB | `iot_thresholds` 외 5개 | 온디맨드, `iot_sensor_readings` · `iot_alert_dedup`은 TTL `expires_at` | 쓴 만큼 과금. 측정 이력은 1시간, 중복 방지 키는 5분 뒤 자동 삭제 |
| CloudWatch Logs | `iot-rule-errors` | 7일 보관 | 규칙 에러 액션 |
| IoT Rule | `iot_ingest_to_sqs` | `SELECT *, timestamp() AS received_at FROM 'sensors/+/telemetry'` | step1 브리지와 같은 SQL |
| IoT 정책 · 장치 인증서 | `iot-step3-sensor-policy` | 아래 2.2 | simulator · verify가 IoT Core에 붙는 신분증 |
| IAM 역할 | `iot-step3-iot-rule-role` | IoT만 맡을 수 있음 | 규칙이 SQS에 넣고 로그를 쓸 권한 |
| IAM 사용자 | `iot-step3-sensor-worker` · `iot-step3-dashboard-api` | 아래 2.3 | 3.6 Pod가 쓸 키 (step4에서 Pod Identity로 교체) |

이름이 `iot-step3-*`인 것(IAM · IoT 정책)과 태그를 붙일 수 있는 것에는 3.0과 같은 태그 `Organization=iot` · `Project=step3`를 붙인다.

### 2.2 IoT 정책: 장치가 할 수 있는 것

`infra/step3/aws/iam/iot-device-policy.json`:

| 허용 | 대상 | 뜻 |
| --- | --- | --- |
| `iot:Connect` | client ID **`iot-sensor-sim`** · **`iot-sensor-verify`** 만 | 인증서가 있어도 다른 이름으로는 못 붙는다. simulator(WSL)와 verify Job(3.6)이 이름을 나눠 써서 동시에 붙어도 서로 끊지 않는다 |
| `iot:Publish` | 토픽 **`sensors/*/telemetry`** 만 | 다른 토픽으로 보내기 · 구독(Subscribe) · 받기(Receive)는 없음. 센서는 보내기만 한다 |

### 2.3 앱 IAM 사용자: 실제 쓰는 호출만

코드에서 부르는 AWS 호출을 그대로 옮겼다 (`services/*/app/`). 테이블 · 큐 · 토픽 **ARN까지** 정했다.

| 사용자 | 허용 | 대상 |
| --- | --- | --- |
| `iot-step3-sensor-worker` | `sqs:GetQueueUrl` · `ReceiveMessage` · `DeleteMessage` | `iot-ingest-queue` |
| | `sns:Publish` | `iot-alert-topic` |
| | `dynamodb:Scan` · `GetItem` | `iot_thresholds` (임계치 읽기 · 시작 전 확인) |
| | `dynamodb:GetItem` · `UpdateItem` | `iot_sensor_state` |
| | `dynamodb:PutItem` | `iot_sensor_readings` · `iot_anomalies` · `iot_alert_history` |
| | `dynamodb:PutItem` · `DeleteItem` | `iot_alert_dedup` |
| `iot-step3-dashboard-api` | `dynamodb:Scan` · `GetItem` | `iot_sensor_state` · `iot_thresholds` |
| | `dynamodb:Query` | `iot_sensor_readings` · `iot_anomalies` · `iot_alert_history` |

- dashboard-api는 **쓰기 권한이 하나도 없다** (코드도 읽기만 한다).
- `iot_thresholds`의 `GetItem`은 3.6의 **시작 전 확인 init container**(키 · 권한 · 리전을 배포 때 잡는다)가 쓴다.
- 테이블 목록 보기(`ListTables`) · 테이블 만들기 · 지우기는 둘 다 없다 → 8장에서 거부되는 것을 본다.

### 2.4 비밀값은 레포 밖

| 파일 | 내용 | 3.6에서 |
| --- | --- | --- |
| `~/.iot-step3/certs/device.pem.crt` · `private.pem.key` · `AmazonRootCA1.pem` | 장치 인증서 · 개인 키 · Amazon 루트 CA | Secret `iot-device-cert` (verify Job) |
| `~/.iot-step3/keys/aws-sensor-worker.env` · `aws-dashboard-api.env` | `AWS_ACCESS_KEY_ID=` · `AWS_SECRET_ACCESS_KEY=` 두 줄 | Secret `aws-sensor-worker` · `aws-dashboard-api` (`--from-env-file`) |
| `~/.iot-step3/aws.env` | 계정 · 토픽 ARN · 큐 URL · IoT 엔드포인트 (비밀 아님) | ConfigMap 값 |
| `~/.iot-step3/sim.env` | simulator 연결 설정 | WSL simulator |

개인 키와 액세스 키의 비밀 부분은 **만들 때 한 번만** 받을 수 있다 (다시 볼 수 없음). 그래서 스크립트가 받자마자 권한 600 파일로 저장한다. 파일이 있으면 다시 만들지 않는다.

---

## 3. 만들기

**WSL**:

```bash
cd ~/iot-cloud/iot-app
bash infra/step3/aws/create-resources.sh 내이메일@example.com
```

**이렇게 보이면 성공** (1 ~ 2분, DynamoDB 테이블 만들기가 대부분):

```txt
계정 111122223333 · 리전 ap-northeast-2

== 1/8 SQS: iot-ingest-dlq (14일) · iot-ingest-queue (4일, 3번 받고도 안 지워지면 DLQ)
https://sqs.ap-northeast-2.amazonaws.com/111122223333/iot-ingest-queue
https://sqs.ap-northeast-2.amazonaws.com/111122223333/iot-ingest-dlq

== 2/8 SNS: iot-alert-topic + 이메일 구독 (내이메일@example.com)
구독 요청 보냄 → 메일함에서 'AWS Notification - Subscription Confirmation'의 Confirm subscription 클릭
arn:aws:sns:ap-northeast-2:111122223333:iot-alert-topic

== 3/8 DynamoDB: 테이블 6개 (온디맨드), TTL 2개, 임계치 초기값
만듦      iot_thresholds
만듦      iot_sensor_state
만듦      iot_sensor_readings (TTL expires_at)
만듦      iot_anomalies
만듦      iot_alert_dedup (TTL expires_at)
만듦      iot_alert_history
iot_thresholds: 새로 넣음 3건, 전체 3건

== 4/8 CloudWatch Logs: iot-rule-errors (규칙 에러 기록, 7일 보관)
iot-rule-errors

== 5/8 IAM 역할 iot-step3-iot-rule-role (IoT Rule이 SQS에 넣고 · 에러를 로그에 쓴다)
만듦
arn:aws:iam::111122223333:role/iot-step3-iot-rule-role

== 6/8 IoT Rule iot_ingest_to_sqs: SELECT *, timestamp() AS received_at FROM 'sensors/+/telemetry' → SQS, 에러 → iot-rule-errors
역할 전파 대기 중 (1/12)
만듦

== 7/8 IoT: 정책 iot-step3-sensor-policy, 장치 인증서 (→ /home/<나>/.iot-step3/certs), 엔드포인트
정책 만듦
인증서 만듦: arn:aws:iot:ap-northeast-2:111122223333:cert/0123abcd...
-rw------- 1 <나> <나> 1188 Nov .. ..:.. AmazonRootCA1.pem
-rw------- 1 <나> <나>  110 Nov .. ..:.. certificate-arn.txt
-rw------- 1 <나> <나> 1220 Nov .. ..:.. device.pem.crt
-rw------- 1 <나> <나> 1675 Nov .. ..:.. private.pem.key
엔드포인트 xxxxxxxxxxxxxx-ats.iot.ap-northeast-2.amazonaws.com

== 8/8 IAM 사용자 (앱마다 하나, 실제 쓰는 호출만) · 액세스 키 (→ /home/<나>/.iot-step3/keys)
만듦      iot-step3-sensor-worker
키 만듦   /home/<나>/.iot-step3/keys/aws-sensor-worker.env
만듦      iot-step3-dashboard-api
키 만듦   /home/<나>/.iot-step3/keys/aws-dashboard-api.env

== 완료
...
다음: 메일함에서 SNS 구독 확인 → 안내서 3장부터
```

| 단계 | 하는 일 |
| --- | --- |
| 1 SQS | DLQ를 먼저 만들고, 본 큐의 `RedrivePolicy`가 DLQ ARN을 가리키게 |
| 2 SNS | 토픽 + 이메일 구독 **요청** (확인은 4장) |
| 3 DynamoDB | 테이블 6개(키 구조는 `local/init_aws.py`와 같음) → TTL 2개 → `seed-thresholds.py`가 `services/sensor-worker/thresholds.json`의 3종(temp · humidity · power)을 넣음 |
| 4 Logs | 규칙 에러 로그 그룹, 7일 뒤 자동 삭제 |
| 5 역할 | `iot.amazonaws.com`이 **이 계정의 이 규칙에서만** 맡을 수 있게(`aws:SourceAccount` · `aws:SourceArn`), SQS 넣기 · 로그 쓰기만 |
| 6 규칙 | 새 역할은 몇 초 뒤에야 IoT가 쓸 수 있어서 **"역할 전파 대기 중"** 이 몇 번 보일 수 있다 (정상) |
| 7 IoT | 정책 → 장치 인증서(만들면서 **활성화**) → 정책을 인증서에 붙임 → Amazon 루트 CA 받기 → **ATS 엔드포인트** |
| 8 IAM | 사용자 → 인라인 정책(2.3) → 액세스 키를 바로 파일로 |

> **다시 실행해도 된다.** 이미 있는 것은 `있음`으로 넘어가고, 정책 · 규칙은 레포의 파일 내용으로 다시 쓴다. 인증서 · 키 파일이 있으면 새로 만들지 않는다.

---

## 4. SNS 이메일 구독 확인

메일함에서 **"AWS Notification - Subscription Confirmation"** 메일의 **Confirm subscription**을 누른다 (스팸함도 본다). 그다음:

```bash
set -a; source ~/.iot-step3/aws.env; set +a
aws sns list-subscriptions-by-topic --topic-arn "$ALERT_TOPIC_ARN" \
  --query 'Subscriptions[].[Protocol,Endpoint,SubscriptionArn]' --output table
```

**이렇게 보이면 성공**:

```txt
-----------------------------------------------------------------------------------------------------------
|                                         ListSubscriptionsByTopic                                         |
+-------+-------------------------+-------------------------------------------------------------------------+
|  email|  내이메일@example.com    |  arn:aws:sns:ap-northeast-2:111122223333:iot-alert-topic:1a2b3c4d-...   |
+-------+-------------------------+-------------------------------------------------------------------------+
```

세 번째 칸이 **ARN**이면 확인 완료. **`PendingConfirmation`** 이면 아직 안 눌렀다.

테스트 알림을 한 통 보낸다:

```bash
aws sns publish --topic-arn "$ALERT_TOPIC_ARN" --subject "[IoT TEST] step3.5" --message "SNS 이메일 경로 확인"
```

**이렇게 보이면 성공**: `{"MessageId": "..."}`가 나오고, 1분 안에 제목 **`[IoT TEST] step3.5`** 메일이 온다.

> 3.6부터 sensor-worker가 같은 토픽으로 `[IoT CRIT] power-r01-01 7.56kW` 같은 메일을 보낸다. verify(TC-07 ~ 11)를 돌리면 여러 통이 온다 (정상).

---

## 5. 만든 것 확인

### 5.1 SQS

```bash
aws sqs get-queue-attributes --queue-url "$INGEST_QUEUE_URL" \
  --attribute-names MessageRetentionPeriod VisibilityTimeout RedrivePolicy ApproximateNumberOfMessages \
  --query Attributes
```

**이렇게 보이면 성공**:

```txt
{
    "MessageRetentionPeriod": "345600",
    "VisibilityTimeout": "30",
    "RedrivePolicy": "{\"deadLetterTargetArn\":\"arn:aws:sqs:ap-northeast-2:111122223333:iot-ingest-dlq\",\"maxReceiveCount\":3}",
    "ApproximateNumberOfMessages": "0"
}
```

**`345600`초 = 4일**, **`maxReceiveCount` 3** → `iot-ingest-dlq`, 지금 메시지 **0**.

### 5.2 DynamoDB

```bash
aws dynamodb list-tables --query 'TableNames[?starts_with(@, `iot_`)]' --output text
for t in iot_sensor_readings iot_alert_dedup; do
  printf '%-22s ' $t; aws dynamodb describe-time-to-live --table-name $t --query 'TimeToLiveDescription.[TimeToLiveStatus,AttributeName]' --output text
done
aws dynamodb scan --table-name iot_thresholds \
  --query 'Items[].[sensor_type.S, unit.S, warn_high.N, crit_high.N, consecutive_n.N]' --output table
```

**이렇게 보이면 성공**:

```txt
iot_alert_dedup iot_alert_history iot_anomalies iot_sensor_readings iot_sensor_state iot_thresholds
iot_sensor_readings    ENABLED  expires_at
iot_alert_dedup        ENABLED  expires_at
---------------------------------------
|                Scan                 |
+-----------+-----+-----+-----+-------+
|  temp     |  C  |  30 |  33 |  3    |
|  humidity |  %  |  70 |  78 |  3    |
|  power    |  kW |  6  |  7  |  3    |
+-----------+-----+-----+-----+-------+
```

테이블 **6개**, TTL **`ENABLED`** 2개 (`ENABLING`이면 몇 분 뒤 바뀜), 임계치 **3줄**(순서는 다를 수 있음).

### 5.3 IoT 규칙 · 정책 · 인증서

```bash
aws iot get-topic-rule --rule-name iot_ingest_to_sqs \
  --query 'rule.{sql:sql,disabled:ruleDisabled,toQueue:actions[0].sqs.queueUrl,onError:errorAction.cloudwatchLogs.logGroupName}'
CERT_ID=$(basename "$(cat ~/.iot-step3/certs/certificate-arn.txt)")
aws iot describe-certificate --certificate-id "$CERT_ID" --query 'certificateDescription.status' --output text
aws iot list-attached-policies --target "$(cat ~/.iot-step3/certs/certificate-arn.txt)" --query 'policies[].policyName' --output text
echo "$IOT_ENDPOINT"
```

**이렇게 보이면 성공**:

```txt
{
    "sql": "SELECT *, timestamp() AS received_at FROM 'sensors/+/telemetry'",
    "disabled": false,
    "toQueue": "https://sqs.ap-northeast-2.amazonaws.com/111122223333/iot-ingest-queue",
    "onError": "iot-rule-errors"
}
ACTIVE
iot-step3-sensor-policy
xxxxxxxxxxxxxx-ats.iot.ap-northeast-2.amazonaws.com
```

| 확인 | 뜻 |
| --- | --- |
| `disabled: false` | 규칙이 켜져 있다 |
| `ACTIVE` | 인증서가 활성 (비활성 인증서로는 TLS 연결이 거부된다) |
| `iot-step3-sensor-policy` | 인증서에 정책이 붙어 있다 (안 붙어 있으면 연결은 돼도 아무것도 못 한다) |
| **`-ats`** 엔드포인트 | Amazon Trust Services 인증서를 쓰는 주소. `AmazonRootCA1.pem`으로 서버를 검증한다 |

---

## 6. WSL simulator → IoT Core → SQS

**이번 단계의 완료 기준.** simulator를 **30초만** 돌려 큐에 도착하는지 본다.

```bash
cd ~/iot-cloud/iot-app/simulator
source ../.venv/bin/activate
set -a; source ~/.iot-step3/sim.env; set +a
python -m sim --publisher mqtt --duration 30 --no-console
```

**이렇게 보이면 성공**:

```txt
... INFO sim.publishers.mqtt: MQTT 연결됨: xxxxxxxxxxxxxx-ats.iot.ap-northeast-2.amazonaws.com:8883 (TLS=True)
... INFO sim.simulator: 시작: 센서 6개, 주기 5.0초, seq 시작값 17........
... INFO sim.simulator: 종료: 총 36건 발행
```

**`MQTT 연결됨 ... :8883 (TLS=True)`** = 인증서로 IoT Core에 붙었다 (step1의 1883 평문과 다름). 발행 건수는 36 ~ 42건.

큐를 본다:

```bash
deactivate; cd ~/iot-cloud/iot-app
aws sqs get-queue-attributes --queue-url "$INGEST_QUEUE_URL" --attribute-names ApproximateNumberOfMessages --query Attributes --output text
aws sqs receive-message --queue-url "$INGEST_QUEUE_URL" --max-number-of-messages 1 --visibility-timeout 0 \
  --query 'Messages[0].Body' --output text | python3 -m json.tool
```

**이렇게 보이면 성공**:

```txt
36
{
    "v": 1,
    "msg_id": "........-....-....-....-............",
    "sensor_id": "temp-r01-01",
    "type": "temp",
    "value": 24.1,
    "unit": "C",
    "ts": "2026-11-..T..:..:.....Z",
    "seq": 17........,
    "received_at": 17........
}
```

- 큐의 메시지 수 = simulator가 발행한 건수 (몇 초 늦게 따라올 수 있다).
- 본문 맨 끝 **`received_at`** = IoT 규칙의 `timestamp()`가 붙인 값 (센서는 보내지 않는 필드). step1 브리지가 하던 일을 **IoT Rule이 한다**.
- `--visibility-timeout 0`으로 봐서 메시지는 큐에 그대로 남는다 (받은 횟수만 1 늘어남, 3번이면 DLQ로 가니 여러 번 보지 않는다).

> 필드는 `simulator/sim/message.py`가 정한 그대로다 (`v`는 스키마 버전). 센서 · 값은 다를 수 있고 `received_at`이 있으면 된다.

---

## 7. 막혀야 할 것이 막히는지

### 7.1 정책에 없는 client ID는 연결 거부

```bash
cd ~/iot-cloud/iot-app/simulator && source ../.venv/bin/activate
SIM_MQTT_CLIENT_ID=intruder python -m sim --publisher mqtt --duration 5 --no-console
deactivate; cd ..
```

**이렇게 보이면 성공** (15초쯤 걸림):

```txt
... ERROR sim.__main__: 연결 실패: 15초 안에 xxxxxxxxxxxxxx-ats.iot.ap-northeast-2.amazonaws.com:8883에 연결하지 못했습니다 (엔드포인트, 포트, 인증서, IoT 정책의 client ID를 확인하세요)
```

같은 인증서인데 **client ID만 다르면** IoT Core가 연결을 끊는다 (`iot:Connect`가 `iot-sensor-sim` · `iot-sensor-verify`만 허용). 인증서가 새어도 아무 이름으로나 붙을 수 없다. 중간에 `MQTT 연결 끊김` 경고가 여러 번 보일 수 있다.

### 7.2 JSON이 아닌 메시지는 큐에 안 들어간다

관리자 자격으로 IoT Core에 직접 한 건 보낸다 (장치 인증서 없이, IAM으로):

```bash
BEFORE=$(aws sqs get-queue-attributes --queue-url "$INGEST_QUEUE_URL" --attribute-names ApproximateNumberOfMessages --query Attributes.ApproximateNumberOfMessages --output text)
aws iot-data publish --endpoint-url "https://$IOT_ENDPOINT" --topic sensors/test-r00-01/telemetry \
  --cli-binary-format raw-in-base64-out --payload 'not-json'
sleep 15
AFTER=$(aws sqs get-queue-attributes --queue-url "$INGEST_QUEUE_URL" --attribute-names ApproximateNumberOfMessages --query Attributes.ApproximateNumberOfMessages --output text)
echo "큐: $BEFORE → $AFTER"
aws logs tail iot-rule-errors --since 10m --format short | tail -3
```

**이렇게 보이면 성공**: **`큐: 36 → 36`** (늘지 않음).

마지막 줄(규칙 에러 로그)은 둘 중 하나다. **본 결과를 11장 표에 적는다.**

| 로그 | 뜻 |
| --- | --- |
| 한 줄 생김 (`"ruleName":"iot_ingest_to_sqs"` · `"topic":"sensors/test-r00-01/telemetry"` · 원본 base64 · 실패 이유) | 규칙이 실패를 **에러 액션**으로 넘겼다. step1 `out/iot-rule-errors.jsonl`과 같은 역할 |
| 아무것도 없음 | SQL 단계(`*` 와 `timestamp()`를 함께 고르는데 본문이 JSON이 아님)에서 멈춰 **액션까지 가지 않았다**. 이때 에러 액션은 부르지 않는다 → 이 실패는 IoT 로깅(`AWSIotLogsV2`)을 켜야 보인다 |

어느 쪽이든 **JSON이 아니면 큐에 들어가지 않는다**는 결과는 같다. 기능 명세(`docs/functional-spec.md` 5.2)는 "에러 로그에 기록"이라고 적었으므로, 아무것도 없으면 명세를 실제 동작에 맞게 고친다.

---

## 8. 앱용 IAM 사용자 권한 확인

각 키로 **허락한 호출은 되고, 안 한 호출은 거부되는지** 본다. 괄호 `( )` 안에서 키를 읽어 이 상자에서만 쓰고 끝나면 원래 관리자 자격으로 돌아온다.

> 새 키는 만든 뒤 **10 ~ 30초** 지나야 쓸 수 있다. `InvalidClientTokenId`가 나오면 잠시 뒤 다시.

### 8.1 sensor-worker

```bash
( set -a; source ~/.iot-step3/keys/aws-sensor-worker.env; set +a
  aws sts get-caller-identity --query Arn --output text
  aws sqs get-queue-url --queue-name iot-ingest-queue --query QueueUrl --output text
  aws dynamodb get-item --table-name iot_thresholds --key '{"sensor_type":{"S":"power"}}' --query 'Item.crit_high.N' --output text
  aws dynamodb list-tables 2>&1 | tail -1
  aws sqs get-queue-url --queue-name iot-ingest-dlq 2>&1 | tail -1 )
```

**이렇게 보이면 성공**:

```txt
arn:aws:iam::111122223333:user/iot-step3-sensor-worker
https://sqs.ap-northeast-2.amazonaws.com/111122223333/iot-ingest-queue
7
An error occurred (AccessDeniedException) when calling the ListTables operation: User: arn:aws:iam::111122223333:user/iot-step3-sensor-worker is not authorized to perform: dynamodb:ListTables ...
An error occurred (AccessDenied) when calling the GetQueueUrl operation: ...
```

| 호출 | 결과 | 이유 |
| --- | --- | --- |
| 본 큐 주소 받기 | **됨** | `sqs:GetQueueUrl` on `iot-ingest-queue` |
| 임계치 1건 읽기 | **됨** (`7` = power 위험 기준) | `GetItem` on `iot_thresholds` |
| 테이블 목록 | **거부** | `ListTables` 없음 |
| **DLQ** 주소 받기 | **거부** | DLQ는 허락 안 함 (worker는 DLQ를 볼 일이 없다) |

### 8.2 dashboard-api

```bash
( set -a; source ~/.iot-step3/keys/aws-dashboard-api.env; set +a
  aws sts get-caller-identity --query Arn --output text
  aws dynamodb get-item --table-name iot_thresholds --key '{"sensor_type":{"S":"temp"}}' --query 'Item.crit_high.N' --output text
  aws dynamodb put-item --table-name iot_thresholds --item '{"sensor_type":{"S":"hack"}}' 2>&1 | tail -1
  aws sqs get-queue-url --queue-name iot-ingest-queue 2>&1 | tail -1 )
```

**이렇게 보이면 성공**:

```txt
arn:aws:iam::111122223333:user/iot-step3-dashboard-api
33
An error occurred (AccessDeniedException) when calling the PutItem operation: User: arn:aws:iam::111122223333:user/iot-step3-dashboard-api is not authorized to perform: dynamodb:PutItem ...
An error occurred (AccessDenied) when calling the GetQueueUrl operation: ...
```

- **`33`** = 3.6 init container가 할 "시작 전 확인"과 같은 호출이 이 키로 된다.
- 임계치 **쓰기는 거부**, SQS는 **아예 못 봄**. dashboard-api 키가 새도 데이터를 바꾸거나 큐를 비울 수 없다.

---

## 9. 큐 비우기 · 다음 단계로 넘기는 것

6장 메시지는 받을 worker가 아직 없다(3.6). 남겨 두면 3.6에서 worker가 오래된 메시지부터 처리하므로 비운다.

```bash
aws sqs purge-queue --queue-url "$INGEST_QUEUE_URL"
sleep 60
aws sqs get-queue-attributes --queue-url "$INGEST_QUEUE_URL" --attribute-names ApproximateNumberOfMessages ApproximateNumberOfMessagesNotVisible --query Attributes --output text
```

**이렇게 보이면 성공**: `0	0` (비우기는 최대 60초 걸린다).

> **simulator는 켜 두지 않는다.** 3.6부터도 확인할 때만 켜고 끝나면 끈다 (받는 쪽 없이 돌리면 큐에 쌓이고 4일 뒤 버려진다. 켜 둔 만큼 요청 요금도 나간다).

3.6에서 쓰는 것:

| 3.6에서 | 출처 |
| --- | --- |
| Secret `aws-sensor-worker` · `aws-dashboard-api` | `--from-env-file=~/.iot-step3/keys/aws-<앱>.env` |
| Secret `iot-device-cert` (verify Job) | `~/.iot-step3/certs/` 세 파일 |
| ConfigMap `AWS_REGION` · `ALERT_TOPIC_ARN` | `~/.iot-step3/aws.env` |
| verify Job의 `SIM_MQTT_HOST` · `SIM_MQTT_CLIENT_ID=iot-sensor-verify` | `IOT_ENDPOINT` · 2.2 정책 |

> 모두 지우는 것은 3.14: `bash infra/step3/aws/delete-resources.sh` (`delete` 입력 → 거꾸로 지우고 남은 개수 0 확인, 레포 밖 인증서 · 키 파일도 지움).

### 9.1 단계를 마칠 때: 요금 멈추기

3.5부터는 AWS 서비스를 쓰므로 **단계를 마칠 때마다** 아래 한 줄로 요금이 붙는 것을 멈춘다 (클러스터를 켜 두었다면 EC2도 정지).

```bash
cd ~/iot-cloud/iot-app
bash infra/step3/stop-step.sh
```

**이렇게 보이면 성공** (끝 부분):

```txt
== 4/4 남은 요금 점검 (리전 ap-northeast-2)
iot-step3-instance-cp	stopped	-
iot-step3-instance-worker1	stopped	-
iot-step3-instance-worker2	stopped	-
EBS 볼륨          3개 · 90GB   (정지해도 과금. 지우는 것은 3.14)
Elastic IP        0개           (0이어야 함)
NAT Gateway       0개           (0이어야 함)
Load Balancer     0개           (0이어야 함, step3는 NodePort)
SQS 메시지        본 큐 0 · DLQ 0   (본 큐가 늘면 누군가 아직 보내는 중)
...
끝: 시간당 요금 없음. 남는 것은 EBS 90GB 저장 요금뿐이다.
다음 단계 시작: bash infra/step3/ec2/start-cluster.sh
```

| 스크립트가 하는 일 | 이유 |
| --- | --- |
| 1 WSL simulator · port-forward 끄기 | simulator가 돌면 IoT Core 연결 · 메시지 · SQS · DynamoDB 요청이 계속 과금된다 |
| 2 verify Job이 돌고 있으면 멈춤 | 중간에 끄면 결과가 남지 않는다 (끝난 뒤 다시 실행) |
| 3 EC2 정지 (`stop-cluster.sh`, worker → cp) | **가장 큰 요금** (t3.medium 3대 · 공인 IPv4 3개는 켜져 있는 시간만큼) |
| 4 남은 요금 점검 | 인스턴스 모두 `stopped`, Elastic IP · NAT · LB 0개, 큐에 쌓이는 메시지 없음 |

- **지우지는 않는다.** SQS · SNS · DynamoDB(온디맨드) · IoT Core · Logs는 **쓴 만큼만** 과금되므로 보내는 쪽만 끄면 0에 가깝고, 다음 단계에서 그대로 이어 쓴다. 정지한 동안 남는 요금은 **EBS 90GB 저장**뿐이다. 모두 지우는 것은 3.14.
- 다음 단계를 시작할 때는 `bash infra/step3/ec2/start-cluster.sh` (노드 Ready 확인 후 진행). simulator는 켜지 않는다.

---

## 10. 문제 해결

#### P1. 스크립트가 `AccessDenied` / `not authorized to perform: iam:CreateUser` 등으로 멈춤

WSL의 AWS CLI 사용자에게 SQS · SNS · DynamoDB · Logs · IoT · IAM을 만들 권한이 없다. 관리자 권한 사용자로 실행한다. 멈춘 뒤 다시 실행해도 된다 (있는 것은 건너뜀).

#### P2. `QueueAlreadyExists` / `A queue already exists with the same name and a different value for attribute`

같은 이름의 큐가 다른 설정으로 이미 있다 (예전 실습). 안에 필요한 메시지가 없으면 지우고(`aws sqs delete-queue --queue-url ...`) **60초 뒤** 다시 실행한다 (SQS는 같은 이름을 60초 동안 못 만든다).

#### P3. 6/8 규칙에서 12번 기다린 뒤 `InvalidRequestException ... unable to assume role`

IAM 전파가 더 늦다. 1분 뒤 스크립트를 다시 실행한다.

#### P4. 6장 `연결 실패: 15초 안에 ... 연결하지 못했습니다` (client ID는 `iot-sensor-sim`)

```bash
cat ~/.iot-step3/sim.env
openssl s_client -connect "$IOT_ENDPOINT:8883" -CAfile ~/.iot-step3/certs/AmazonRootCA1.pem \
  -cert ~/.iot-step3/certs/device.pem.crt -key ~/.iot-step3/certs/private.pem.key < /dev/null 2>&1 | grep -E "Verify return|CONNECTED"
```

- `CONNECTED`가 없음 → 회사 · 학교 네트워크가 **8883 포트**를 막는다. 다른 네트워크(휴대폰 핫스팟 등)에서 다시.
- `Verify return code: 0 (ok)`가 아님 → CA 파일이 깨졌다. `rm ~/.iot-step3/certs/AmazonRootCA1.pem` 후 스크립트 다시 실행.
- 둘 다 정상 → 5.3에서 인증서 `ACTIVE` · 정책 붙음 확인. `SIM_MQTT_CLIENT_ID`가 `iot-sensor-sim`인지.

#### P5. simulator는 `종료: 총 36건 발행`인데 큐가 `0`

IoT Core까지는 왔고 규칙에서 막혔다.

- 5.3 `disabled`가 `false`인지, SQL 토픽이 `sensors/+/telemetry`인지.
- `aws logs tail iot-rule-errors --since 10m` 에 `SQS` 관련 실패가 있으면 역할 권한 문제 → `aws iam get-role-policy --role-name iot-step3-iot-rule-role --policy-name iot-step3-iot-rule`.

#### P6. 테스트 메일이 안 옴

스팸함 확인. 4장 구독이 `PendingConfirmation`이면 확인 메일을 못 받은 것 → 스크립트를 같은 이메일로 다시 실행하면 구독 요청을 다시 보낸다 (확인 메일 링크는 3일 유효).

#### P7. 8장 `InvalidClientTokenId` / `The security token included in the request is invalid`

새 키가 아직 퍼지지 않았다. 30초 뒤 다시. 계속되면 키 파일 내용이 깨졌는지 확인(`wc -l ~/.iot-step3/keys/*.env` → 각 2줄).

#### P8. 8장에서 거부돼야 할 호출이 됨

관리자 자격이 섞였다. 상자의 괄호 `( ... )`를 빠뜨렸거나 `AWS_PROFILE`을 쓰는 중이다. `aws sts get-caller-identity` 첫 줄이 `user/iot-step3-...`인지 본다.

#### P9. `seed-thresholds.py` → `AWS_ENDPOINT_URL이 설정돼 있다`

step1 로컬 설정을 읽은 터미널이다. 새 터미널에서 다시 실행한다.

#### P10. `aws logs tail` → `Invalid choice`

AWS CLI v1이다. `aws --version`이 `aws-cli/2.`로 시작해야 한다 (3.0에서 설치한 v2인지 확인).

---

## 11. 결과 요약

### 완료 기준

| 확인 | 기준 | 어디서 |
| --- | --- | --- |
| 만들기 | `create-resources.sh` 8단계 끝, `~/.iot-step3/` 에 인증서 3개 · 키 파일 2개 · `aws.env` · `sim.env` | 3장 |
| SNS | 구독 확인(ARN), 테스트 메일 수신 | 4장 |
| SQS | 4일 · 30초 · `maxReceiveCount` 3 → DLQ | 5.1 |
| DynamoDB | 테이블 6개, TTL 2개 `ENABLED`, 임계치 3건 | 5.2 |
| IoT | 규칙 켜짐, 인증서 `ACTIVE` + 정책, ATS 엔드포인트 | 5.3 |
| **데이터 경로** | **WSL simulator(8883 mTLS) → IoT Core → 규칙 → SQS 도착, `received_at` 붙음** | 6장 |
| 거부 | 다른 client ID 연결 거부, 비JSON은 큐에 안 들어감 | 7장 |
| 최소 권한 | 앱 키로 허락한 호출만 됨 (ListTables · DLQ · PutItem 거부) | 8장 |
| 정리 | 큐 0건, `stop-step.sh` 끝에 **`시간당 요금 없음`** | 9장 · 9.1 |

### 상태 (시작 → 끝)

| 항목 | 시작 (3.4 끝) | 끝 (3.5) |
| --- | --- | --- |
| 클러스터 | 3노드 `Ready` | 변화 없음 |
| AWS 서비스 | EC2 · VPC만 | + SQS 2 · SNS 1(이메일) · DynamoDB 6 · Logs 1 · IoT 규칙 · 정책 · 인증서 · IAM 역할 1 · 사용자 2 |
| 레포 밖 비밀값 | EC2 키 · ssh_config · join 명령 | + `certs/` · `keys/` · `aws.env` · `sim.env` |
| simulator | step1 로컬 | IoT Core로 발행 확인 (꺼 둠. 3.6부터 확인할 때만 켬) |

### 실제 실행 결과 (실행 후 채움)

| 항목 | 결과 |
| --- | --- |
| 실행 날짜 | |
| `create-resources.sh` 걸린 시간 · 역할 전파 대기 횟수 | |
| 6장 발행 건수 / 큐 도착 건수 | |
| 7.2 규칙 에러 로그 (줄 생김 / 없음) | |
| 8장 거부 메시지 확인 | |

다음 단계: **3.6 원시 매니페스트로 배포** (ns `iot`, ConfigMap, Secret 3개, 앱 3개 Deployment · Service, 시작 전 확인 init container, verify Job).
