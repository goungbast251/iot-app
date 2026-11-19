# shellcheck shell=bash disable=SC2034  # 변수는 이 파일을 source 하는 스크립트가 쓴다
# step3.5 AWS 서비스 스크립트(create · delete-resources.sh)가 함께 읽는 설정
#   직접 실행하지 않는다. 각 스크립트가 source 로 읽는다

export AWS_REGION="${AWS_REGION:-ap-northeast-2}"
export AWS_DEFAULT_REGION="$AWS_REGION"
export AWS_PAGER=""

ORG="iot"
PROJECT="step3"
PREFIX="$ORG-$PROJECT"

# 앱이 쓰는 이름 (코드 기본값 · step1 ~ 2.4와 같게 두어 ConfigMap에 큐 · 테이블 이름을 따로 줄 필요가 없다)
QUEUE="iot-ingest-queue"
DLQ="iot-ingest-dlq"
TOPIC="iot-alert-topic"
TABLE_PREFIX="iot_"
# (테이블 이름 접미사, 파티션 키, 정렬 키, TTL 속성) — local/init_aws.py 의 TABLES와 같다
TABLES=(
  "thresholds     sensor_type -  -"
  "sensor_state   sensor_id   -  -"
  "sensor_readings sensor_id  sk expires_at"
  "anomalies      day         sk -"
  "alert_dedup    alert_key   -  expires_at"
  "alert_history  day         sk -"
)
RULE="iot_ingest_to_sqs"
RULE_SQL="SELECT *, timestamp() AS received_at FROM 'sensors/+/telemetry'"
LOG_GROUP="iot-rule-errors"
LOG_RETENTION_DAYS=7

# 실습용 이름 (iot-step3-*)
RULE_ROLE="$PREFIX-iot-rule-role"
DEVICE_POLICY="$PREFIX-sensor-policy"
APP_USERS=("sensor-worker" "dashboard-api")   # IAM 사용자 iot-step3-<이름>, 정책 iam/<이름>.json

# 비밀값은 레포 밖에만
SECRET_DIR="$HOME/.iot-step3"
CERT_DIR="$SECRET_DIR/certs"
KEY_DIR="$SECRET_DIR/keys"
AWS_ENV="$SECRET_DIR/aws.env"     # 3.6 ConfigMap에 넣을 값 (ARN · 엔드포인트, 비밀 아님)
SIM_ENV="$SECRET_DIR/sim.env"     # WSL simulator 연결 설정

IAM_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/iam"

# 태그: CLI마다 형식이 다르다
TAGS_KV=("Key=Organization,Value=$ORG" "Key=Project,Value=$PROJECT")   # sqs 외 대부분
TAGS_JSON="[{\"Key\":\"Organization\",\"Value\":\"$ORG\"},{\"Key\":\"Project\",\"Value\":\"$PROJECT\"}]"

# 정책 템플릿의 REGION · ACCOUNT_ID 를 채워 출력
render() { sed -e "s/REGION/$AWS_REGION/g" -e "s/ACCOUNT_ID/$ACCOUNT_ID/g" "$IAM_DIR/$1"; }

say() { printf '\n== %s\n' "$*"; }
