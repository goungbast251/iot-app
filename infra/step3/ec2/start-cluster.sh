#!/usr/bin/env bash
# step3.0 클러스터 기동: 보안 그룹 허용 IP 갱신 → cp → worker 순서
# 공인 IP는 기동할 때마다 바뀐다 → 마지막에 노드 표와 ~/.iot-step3/ssh_config 를 새로 만든다
# 실행: bash infra/step3/ec2/start-cluster.sh   (레포 맨 위에서)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"

# 보안 그룹: SSH · NodePort 허용 IP를 지금 내 공인 IP로 바꾼다. 접속 장소(집 · 학원)가 바뀌면 공인 IP도 바뀐다
MY_IP="$(my_ip)"
SG_ID=$(aws ec2 describe-security-groups \
  --filters "$F_ORG" "$F_PROJECT" "Name=group-name,Values=$PREFIX-sg-node" \
  --query 'SecurityGroups[0].GroupId' --output text)
for RANGE in 22-22 30000-32767; do
  FROM=${RANGE%-*}
  for CIDR in $(aws ec2 describe-security-groups --group-ids "$SG_ID" \
      --query "SecurityGroups[0].IpPermissions[?FromPort==\`$FROM\`].IpRanges[].CidrIp" --output text); do
    aws ec2 revoke-security-group-ingress --group-id "$SG_ID" --protocol tcp --port "$RANGE" --cidr "$CIDR" > /dev/null
  done
  aws ec2 authorize-security-group-ingress --group-id "$SG_ID" --protocol tcp --port "$RANGE" --cidr "$MY_IP" > /dev/null
done
echo "Security group: $SG_ID (SSH · NodePort 허용: $MY_IP)"

CP=$(ids stopped cp)
if [ -n "$CP" ]; then
  # shellcheck disable=SC2086
  aws ec2 start-instances --instance-ids $CP > /dev/null
  # shellcheck disable=SC2086
  aws ec2 wait instance-running --instance-ids $CP
  echo "running: cp"
fi

WORKERS=$(ids stopped worker1 worker2)
if [ -n "$WORKERS" ]; then
  # shellcheck disable=SC2086
  aws ec2 start-instances --instance-ids $WORKERS > /dev/null
  # shellcheck disable=SC2086
  aws ec2 wait instance-running --instance-ids $WORKERS
  echo "running: worker1 · worker2"
fi

show_nodes
echo "WSL simulator는 클러스터가 다시 Ready가 된 뒤에 켠다 (3.2 이후)."
