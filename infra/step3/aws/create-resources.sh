#!/usr/bin/env bash
# step3.5 AWS 서비스 만들기: SQS · SNS · DynamoDB · CloudWatch Logs · IoT Core · IAM
#   여러 번 실행해도 된다 (이미 있으면 그대로 두고 넘어간다)
#   비밀값(장치 인증서 · 키, IAM 액세스 키)은 레포 밖 ~/.iot-step3/ 에만 쓴다
# 실행: bash infra/step3/aws/create-resources.sh 알림받을@이메일   (레포 맨 위에서)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"

EMAIL="${1:-}"
if ! [[ "$EMAIL" =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ ]]; then
  echo "사용: bash $0 알림받을@이메일" >&2; exit 1
fi
if [ -n "${AWS_ENDPOINT_URL:-}" ]; then
  echo "AWS_ENDPOINT_URL이 설정돼 있다 (step1 로컬 설정). 새 터미널에서 다시 실행한다." >&2; exit 1
fi
PY="python3"; [ -x .venv/bin/python ] && PY=".venv/bin/python"

ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
echo "계정 $ACCOUNT_ID · 리전 $AWS_REGION"
mkdir -p "$CERT_DIR" "$KEY_DIR" && chmod 700 "$SECRET_DIR" "$CERT_DIR" "$KEY_DIR"

# ---------------------------------------------------------------- 1. SQS
say "1/8 SQS: $DLQ (14일) · $QUEUE (4일, 3번 받고도 안 지워지면 DLQ)"
DLQ_URL=$(aws sqs create-queue --queue-name "$DLQ" \
  --attributes MessageRetentionPeriod=1209600 \
  --tags "Organization=$ORG,Project=$PROJECT" --query QueueUrl --output text)
DLQ_ARN="arn:aws:sqs:$AWS_REGION:$ACCOUNT_ID:$DLQ"
QUEUE_ATTRS=$(python3 -c 'import json,sys; print(json.dumps({"MessageRetentionPeriod": "345600", "VisibilityTimeout": "30",
  "RedrivePolicy": json.dumps({"deadLetterTargetArn": sys.argv[1], "maxReceiveCount": "3"})}))' "$DLQ_ARN")
QUEUE_URL=$(aws sqs create-queue --queue-name "$QUEUE" --attributes "$QUEUE_ATTRS" \
  --tags "Organization=$ORG,Project=$PROJECT" --query QueueUrl --output text)
echo "$QUEUE_URL"; echo "$DLQ_URL"

# ---------------------------------------------------------------- 2. SNS
say "2/8 SNS: $TOPIC + 이메일 구독 ($EMAIL)"
TOPIC_ARN=$(aws sns create-topic --name "$TOPIC" --tags "${TAGS_KV[@]}" --query TopicArn --output text)
if aws sns list-subscriptions-by-topic --topic-arn "$TOPIC_ARN" \
     --query "Subscriptions[?Protocol=='email' && Endpoint=='$EMAIL'] | length(@)" --output text | grep -q '^0$'; then
  aws sns subscribe --topic-arn "$TOPIC_ARN" --protocol email --notification-endpoint "$EMAIL" > /dev/null
  echo "구독 요청 보냄 → 메일함에서 'AWS Notification - Subscription Confirmation'의 Confirm subscription 클릭"
else
  echo "이미 구독 중 (확인 상태는 3장에서 본다)"
fi
echo "$TOPIC_ARN"

# ---------------------------------------------------------------- 3. DynamoDB
say "3/8 DynamoDB: 테이블 6개 (온디맨드), TTL 2개, 임계치 초기값"
for row in "${TABLES[@]}"; do
  read -r suffix pk sk ttl <<< "$row"
  name="$TABLE_PREFIX$suffix"
  if aws dynamodb describe-table --table-name "$name" > /dev/null 2>&1; then
    echo "있음      $name"; continue
  fi
  keys="AttributeName=$pk,KeyType=HASH"; attrs="AttributeName=$pk,AttributeType=S"
  if [ "$sk" != "-" ]; then keys="$keys AttributeName=$sk,KeyType=RANGE"; attrs="$attrs AttributeName=$sk,AttributeType=S"; fi
  # shellcheck disable=SC2086  # keys · attrs 는 공백으로 나뉜 인수 여러 개
  aws dynamodb create-table --table-name "$name" --billing-mode PAY_PER_REQUEST \
    --key-schema $keys --attribute-definitions $attrs --tags "${TAGS_KV[@]}" > /dev/null
  aws dynamodb wait table-exists --table-name "$name"
  if [ "$ttl" != "-" ]; then
    aws dynamodb update-time-to-live --table-name "$name" \
      --time-to-live-specification "Enabled=true,AttributeName=$ttl" > /dev/null
  fi
  if [ "$ttl" != "-" ]; then echo "만듦      $name (TTL $ttl)"; else echo "만듦      $name"; fi
done
"$PY" "$(dirname "$0")/seed-thresholds.py"

# ---------------------------------------------------------------- 4. CloudWatch Logs
say "4/8 CloudWatch Logs: $LOG_GROUP (규칙 에러 기록, ${LOG_RETENTION_DAYS}일 보관)"
if aws logs describe-log-groups --log-group-name-prefix "$LOG_GROUP" \
     --query "logGroups[?logGroupName=='$LOG_GROUP'] | length(@)" --output text | grep -q '^0$'; then
  aws logs create-log-group --log-group-name "$LOG_GROUP" --tags "Organization=$ORG,Project=$PROJECT"
fi
aws logs put-retention-policy --log-group-name "$LOG_GROUP" --retention-in-days "$LOG_RETENTION_DAYS"
echo "$LOG_GROUP"

# ---------------------------------------------------------------- 5. IoT Rule 역할
say "5/8 IAM 역할 $RULE_ROLE (IoT Rule이 SQS에 넣고 · 에러를 로그에 쓴다)"
if ! aws iam get-role --role-name "$RULE_ROLE" > /dev/null 2>&1; then
  aws iam create-role --role-name "$RULE_ROLE" --tags "${TAGS_KV[@]}" \
    --assume-role-policy-document "$(render iot-rule-trust.json)" > /dev/null
  echo "만듦"
fi
aws iam put-role-policy --role-name "$RULE_ROLE" --policy-name "$PREFIX-iot-rule" \
  --policy-document "$(render iot-rule-policy.json)"
ROLE_ARN="arn:aws:iam::$ACCOUNT_ID:role/$RULE_ROLE"
echo "$ROLE_ARN"

# ---------------------------------------------------------------- 6. IoT Rule
say "6/8 IoT Rule $RULE: $RULE_SQL → SQS, 에러 → $LOG_GROUP"
RULE_PAYLOAD=$(python3 - "$RULE_SQL" "$ROLE_ARN" "$QUEUE_URL" "$LOG_GROUP" <<'EOF'
import json, sys
sql, role, queue, group = sys.argv[1:]
print(json.dumps({
    "sql": sql, "awsIotSqlVersion": "2016-03-23", "ruleDisabled": False,
    "actions": [{"sqs": {"roleArn": role, "queueUrl": queue, "useBase64": False}}],
    "errorAction": {"cloudwatchLogs": {"roleArn": role, "logGroupName": group}},
}))
EOF
)
if aws iot get-topic-rule --rule-name "$RULE" > /dev/null 2>&1; then
  aws iot replace-topic-rule --rule-name "$RULE" --topic-rule-payload "$RULE_PAYLOAD"
  echo "있음 → 같은 내용으로 다시 씀"
else
  # 새로 만든 역할은 몇 초 뒤에야 IoT가 쓸 수 있다 (IAM 전파). 최대 60초 다시 시도
  for i in $(seq 1 12); do
    if aws iot create-topic-rule --rule-name "$RULE" --topic-rule-payload "$RULE_PAYLOAD" \
         --tags "Organization=$ORG&Project=$PROJECT" 2> /tmp/iot-rule-err.txt; then
      echo "만듦"; break
    fi
    grep -qi "assume\|role" /tmp/iot-rule-err.txt || { cat /tmp/iot-rule-err.txt >&2; exit 1; }
    echo "역할 전파 대기 중 ($i/12)"; sleep 5
  done
  aws iot get-topic-rule --rule-name "$RULE" > /dev/null
fi

# ---------------------------------------------------------------- 7. IoT 장치 인증서 · 정책
say "7/8 IoT: 정책 $DEVICE_POLICY, 장치 인증서 (→ $CERT_DIR), 엔드포인트"
if ! aws iot get-policy --policy-name "$DEVICE_POLICY" > /dev/null 2>&1; then
  aws iot create-policy --policy-name "$DEVICE_POLICY" --tags "${TAGS_KV[@]}" \
    --policy-document "$(render iot-device-policy.json)" > /dev/null
  echo "정책 만듦"
fi
if [ ! -s "$CERT_DIR/device.pem.crt" ]; then
  aws iot create-keys-and-certificate --set-as-active \
    --certificate-pem-outfile "$CERT_DIR/device.pem.crt" \
    --private-key-outfile "$CERT_DIR/private.pem.key" \
    --query certificateArn --output text > "$CERT_DIR/certificate-arn.txt"
  echo "인증서 만듦: $(cat "$CERT_DIR/certificate-arn.txt")"
else
  echo "인증서 있음: $(cat "$CERT_DIR/certificate-arn.txt")"
fi

aws iot attach-policy --policy-name "$DEVICE_POLICY" --target "$(cat "$CERT_DIR/certificate-arn.txt")"
if [ ! -s "$CERT_DIR/AmazonRootCA1.pem" ]; then
  curl -fsS -o "$CERT_DIR/AmazonRootCA1.pem" https://www.amazontrust.com/repository/AmazonRootCA1.pem
fi
chmod 600 "$CERT_DIR"/*
IOT_ENDPOINT=$(aws iot describe-endpoint --endpoint-type iot:Data-ATS --query endpointAddress --output text)
ls -l "$CERT_DIR"
echo "엔드포인트 $IOT_ENDPOINT"

# ---------------------------------------------------------------- 8. 앱용 IAM 사용자
say "8/8 IAM 사용자 (앱마다 하나, 실제 쓰는 호출만) · 액세스 키 (→ $KEY_DIR)"
for app in "${APP_USERS[@]}"; do
  user="$PREFIX-$app"
  if ! aws iam get-user --user-name "$user" > /dev/null 2>&1; then
    aws iam create-user --user-name "$user" --tags "${TAGS_KV[@]}" > /dev/null
    echo "만듦      $user"
  fi
  aws iam put-user-policy --user-name "$user" --policy-name "$user" --policy-document "$(render "$app.json")"
  keyfile="$KEY_DIR/aws-$app.env"
  if [ ! -s "$keyfile" ]; then
    read -r kid secret < <(aws iam create-access-key --user-name "$user" \
      --query 'AccessKey.[AccessKeyId,SecretAccessKey]' --output text)
    ( umask 077; printf 'AWS_ACCESS_KEY_ID=%s\nAWS_SECRET_ACCESS_KEY=%s\n' "$kid" "$secret" > "$keyfile" )
    echo "키 만듦   $keyfile"
  else
    echo "키 있음   $keyfile"
  fi
done

# ---------------------------------------------------------------- 결과 파일
( umask 077
  cat > "$AWS_ENV" <<EOF
# create-resources.sh 가 만든 값 (비밀 아님). 3.6 ConfigMap에 넣는다
AWS_REGION=$AWS_REGION
ACCOUNT_ID=$ACCOUNT_ID
ALERT_TOPIC_ARN=$TOPIC_ARN
INGEST_QUEUE_URL=$QUEUE_URL
IOT_ENDPOINT=$IOT_ENDPOINT
EOF
  cat > "$SIM_ENV" <<EOF
# WSL simulator → AWS IoT Core (mTLS 8883). 사용: set -a; source $SIM_ENV; set +a
SIM_MQTT_HOST=$IOT_ENDPOINT
SIM_MQTT_CA=$CERT_DIR/AmazonRootCA1.pem
SIM_MQTT_CERT=$CERT_DIR/device.pem.crt
SIM_MQTT_KEY=$CERT_DIR/private.pem.key
SIM_MQTT_CLIENT_ID=iot-sensor-sim
EOF
)
say "완료"
ls -l "$SECRET_DIR"/aws.env "$SECRET_DIR"/sim.env "$KEY_DIR"
echo "다음: 메일함에서 SNS 구독 확인 → 안내서 3장부터"
