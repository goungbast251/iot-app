#!/usr/bin/env bash
# step3.5 AWS 서비스 삭제: create-resources.sh 가 만든 것을 거꾸로 지운다
#   되돌릴 수 없다 (DynamoDB 데이터 · 알림 이력 · 장치 인증서 · 액세스 키). step3를 모두 마친 뒤(3.14) 실행한다
#   레포 밖 ~/.iot-step3/ 의 인증서 · 키 · aws.env · sim.env 도 지운다 (EC2 키 · ssh_config는 그대로)
# 실행: bash infra/step3/aws/delete-resources.sh   (레포 맨 위에서)
set -uo pipefail   # -e 없음: 이미 없는 것은 건너뛰고 끝까지 간다
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"

read -r -p "IAM 사용자 · IoT 규칙 · 장치 인증서 · DynamoDB 테이블 6개 · SNS · SQS를 모두 지운다. 계속하려면 delete 입력: " answer
[ "$answer" = "delete" ] || { echo "취소"; exit 1; }
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text) || exit 1

say "IAM 사용자 (키 · 인라인 정책 먼저)"
for app in "${APP_USERS[@]}"; do
  user="$PREFIX-$app"
  aws iam get-user --user-name "$user" > /dev/null 2>&1 || continue
  for kid in $(aws iam list-access-keys --user-name "$user" --query 'AccessKeyMetadata[].AccessKeyId' --output text); do
    aws iam delete-access-key --user-name "$user" --access-key-id "$kid"
  done
  for pol in $(aws iam list-user-policies --user-name "$user" --query 'PolicyNames' --output text); do
    aws iam delete-user-policy --user-name "$user" --policy-name "$pol"
  done
  aws iam delete-user --user-name "$user" && echo "deleted: $user"
done

say "IoT 장치 인증서 · 정책 (정책을 떼고 → 비활성 → 삭제)"
if aws iot get-policy --policy-name "$DEVICE_POLICY" > /dev/null 2>&1; then
  for target in $(aws iot list-targets-for-policy --policy-name "$DEVICE_POLICY" --query 'targets' --output text); do
    aws iot detach-policy --policy-name "$DEVICE_POLICY" --target "$target"
    cert_id="${target##*/}"
    aws iot update-certificate --certificate-id "$cert_id" --new-status INACTIVE
    aws iot delete-certificate --certificate-id "$cert_id" && echo "deleted: certificate $cert_id"
  done
  for ver in $(aws iot list-policy-versions --policy-name "$DEVICE_POLICY" \
                 --query 'policyVersions[?!isDefaultVersion].versionId' --output text); do
    aws iot delete-policy-version --policy-name "$DEVICE_POLICY" --policy-version-id "$ver"
  done
  aws iot delete-policy --policy-name "$DEVICE_POLICY" && echo "deleted: $DEVICE_POLICY"
fi

say "IoT Rule · 역할 · 에러 로그"
aws iot get-topic-rule --rule-name "$RULE" > /dev/null 2>&1 \
  && aws iot delete-topic-rule --rule-name "$RULE" && echo "deleted: $RULE"
if aws iam get-role --role-name "$RULE_ROLE" > /dev/null 2>&1; then
  for pol in $(aws iam list-role-policies --role-name "$RULE_ROLE" --query 'PolicyNames' --output text); do
    aws iam delete-role-policy --role-name "$RULE_ROLE" --policy-name "$pol"
  done
  aws iam delete-role --role-name "$RULE_ROLE" && echo "deleted: $RULE_ROLE"
fi
aws logs delete-log-group --log-group-name "$LOG_GROUP" 2> /dev/null && echo "deleted: $LOG_GROUP"

say "DynamoDB 테이블 6개"
for row in "${TABLES[@]}"; do
  read -r suffix _ <<< "$row"
  name="$TABLE_PREFIX$suffix"
  aws dynamodb delete-table --table-name "$name" > /dev/null 2>&1 && echo "deleting: $name"
done
for row in "${TABLES[@]}"; do
  read -r suffix _ <<< "$row"
  aws dynamodb wait table-not-exists --table-name "$TABLE_PREFIX$suffix" 2> /dev/null
done

say "SNS (구독도 함께 지워진다) · SQS"
aws sns delete-topic --topic-arn "arn:aws:sns:$AWS_REGION:$ACCOUNT_ID:$TOPIC" && echo "deleted: $TOPIC"
for q in "$QUEUE" "$DLQ"; do
  url=$(aws sqs get-queue-url --queue-name "$q" --query QueueUrl --output text 2> /dev/null) || continue
  aws sqs delete-queue --queue-url "$url" && echo "deleted: $q"
done

say "레포 밖 비밀값 (~/.iot-step3/certs · keys · aws.env · sim.env)"
rm -rf "$CERT_DIR" "$KEY_DIR" "$AWS_ENV" "$SIM_ENV" && echo "deleted: local secrets"

say "남은 것 (모두 0이어야 한다)"
left() { printf '%-22s %s\n' "$1" "$2"; }
left "IAM 사용자"   "$(aws iam list-users --query "length(Users[?starts_with(UserName,'$PREFIX-')])" --output text)"
left "IAM 역할"     "$(aws iam list-roles --query "length(Roles[?RoleName=='$RULE_ROLE'])" --output text)"
left "IoT 정책"     "$(aws iot list-policies --query "length(policies[?policyName=='$DEVICE_POLICY'])" --output text)"
left "IoT 규칙"     "$(aws iot list-topic-rules --query "length(rules[?ruleName=='$RULE'])" --output text)"
left "로그 그룹"    "$(aws logs describe-log-groups --log-group-name-prefix "$LOG_GROUP" --query 'length(logGroups)' --output text)"
left "DynamoDB 테이블" "$(aws dynamodb list-tables --query "length(TableNames[?starts_with(@,'$TABLE_PREFIX')])" --output text)"
left "SNS 토픽"     "$(aws sns list-topics --query "length(Topics[?ends_with(TopicArn,':$TOPIC')])" --output text)"
# shellcheck disable=SC2016  # 백틱은 JMESPath 문법
left "SQS 큐"       "$(aws sqs list-queues --queue-name-prefix iot-ingest --query 'length(QueueUrls || `[]`)' --output text)"
echo "SQS는 지운 뒤 60초 안에는 목록에 남아 보일 수 있다"
