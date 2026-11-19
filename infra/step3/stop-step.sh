#!/usr/bin/env bash
# step3.5부터 각 단계(3.x)를 마칠 때마다 실행: 시간당 요금이 붙는 것을 모두 멈추고, 남는 요금을 확인한다
#   1) WSL simulator · port-forward 끄기  2) 돌고 있는 verify Job 확인  3) EC2 정지(worker → cp)  4) 남은 요금 점검
#   AWS 서비스(SQS · SNS · DynamoDB 온디맨드 · IoT Core · Logs)는 쓴 만큼만 과금 → 보내는 쪽(simulator)만 끄면 0에 가깝다
#   지우지는 않는다 (다음 단계에서 그대로 이어 쓴다). 모두 지우는 것은 3.14 delete 스크립트
# 실행: bash infra/step3/stop-step.sh   (레포 맨 위, WSL)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=ec2/env.sh
source "$(dirname "$0")/ec2/env.sh"
cd "$(dirname "$0")/../.."

say() { printf '\n== %s\n' "$*"; }
warn=0

say "1/4 WSL simulator · port-forward 끄기"
if pgrep -f 'python -m sim' > /dev/null; then
  pkill -f 'python -m sim'; sleep 2
  echo "simulator 끔"
else
  echo "simulator 꺼져 있음"
fi
if pgrep -f 'kubectl port-forward' > /dev/null; then
  pkill -f 'kubectl port-forward' || true
  echo "port-forward 터널 끔"
else
  echo "port-forward 없음"
fi

say "2/4 클러스터에서 돌고 있는 verify Job"
if [ -n "$(ids running cp)" ]; then
  busy=$(ssh -o ConnectTimeout=10 cp \
    "kubectl get pods -n iot -l app.kubernetes.io/name=verify --field-selector=status.phase=Running -o name 2>/dev/null" || true)
  if [ -n "$busy" ]; then
    echo "verify가 아직 돌고 있다: $busy" >&2
    echo "→ 끝난 뒤(약 4분) 다시 실행한다. 중간에 끄면 결과가 남지 않고 다음에 켤 때 Job이 실패로 끝난다." >&2
    exit 1
  fi
  echo "없음"
else
  echo "cp가 이미 꺼져 있어 건너뜀"
fi

say "3/4 EC2 정지 (worker → cp)"
if [ -n "$(ids pending,running cp worker1 worker2)" ]; then
  bash infra/step3/ec2/stop-cluster.sh
else
  echo "이미 모두 정지"
fi

say "4/4 남은 요금 점검 (리전 $AWS_REGION)"
# shellcheck disable=SC2016  # 백틱은 JMESPath 문법
aws ec2 describe-instances --filters "$F_ORG" "$F_PROJECT" "Name=instance-state-name,Values=pending,running,stopping,stopped" \
  --query 'Reservations[].Instances[].[Tags[?Key==`Name`]|[0].Value,State.Name,PublicIpAddress||`-`]' --output text | sort
running=$(ids pending,running,stopping cp worker1 worker2)
if [ -n "$running" ]; then echo "!! 아직 정지되지 않은 인스턴스: $running"; warn=1; fi

read -r vcount vgb < <(aws ec2 describe-volumes --filters "$F_ORG" "$F_PROJECT" \
  --query '[length(Volumes), sum(Volumes[].Size)]' --output text)
eips=$(aws ec2 describe-addresses --query 'length(Addresses)' --output text)
nats=$(aws ec2 describe-nat-gateways --filter Name=state,Values=pending,available --query 'length(NatGateways)' --output text)
lbs=$(aws elbv2 describe-load-balancers --query 'length(LoadBalancers)' --output text 2>/dev/null || echo 0)
echo "EBS 볼륨          ${vcount}개 · ${vgb}GB   (정지해도 과금. 지우는 것은 3.14)"
echo "Elastic IP        ${eips}개           (0이어야 함)"
echo "NAT Gateway       ${nats}개           (0이어야 함)"
echo "Load Balancer     ${lbs}개           (0이어야 함, step3는 NodePort)"
[ "$eips" = 0 ] && [ "$nats" = 0 ] && [ "$lbs" = 0 ] || warn=1

if [ -f "$SECRET_DIR/aws.env" ]; then
  # shellcheck disable=SC1091
  source "$SECRET_DIR/aws.env"
  dlq_url="${INGEST_QUEUE_URL%/*}/iot-ingest-dlq"
  q=$(aws sqs get-queue-attributes --queue-url "$INGEST_QUEUE_URL" --attribute-names ApproximateNumberOfMessages --query Attributes.ApproximateNumberOfMessages --output text)
  d=$(aws sqs get-queue-attributes --queue-url "$dlq_url" --attribute-names ApproximateNumberOfMessages --query Attributes.ApproximateNumberOfMessages --output text)
  echo "SQS 메시지        본 큐 ${q} · DLQ ${d}   (본 큐가 늘면 누군가 아직 보내는 중)"
  echo "SQS · SNS · DynamoDB · IoT Core · Logs: 쓴 만큼만 과금 → 보내는 쪽이 없으면 0에 가깝다 (DynamoDB · 로그 저장량 몇 MB)"
fi

if [ "$warn" = 0 ]; then
  echo
  echo "끝: 시간당 요금 없음. 남는 것은 EBS ${vgb}GB 저장 요금뿐이다."
  echo "다음 단계 시작: bash infra/step3/ec2/start-cluster.sh"
else
  echo
  echo "!! 위 '!!' 또는 0이 아닌 항목을 확인한다." >&2
  exit 1
fi
