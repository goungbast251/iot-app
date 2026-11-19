#!/usr/bin/env bash
# step3.0 클러스터 정지: worker → cp 순서 (Control Plane이 마지막까지 동작)
# 정지한 동안 인스턴스 요금은 없고 디스크(EBS) 요금만 나간다
# 실행: bash infra/step3/ec2/stop-cluster.sh   (레포 맨 위에서)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"

# [추가] WSL simulator가 돌고 있으면 끄라고 알린다
#   클러스터가 꺼진 동안 simulator가 돌면 SQS에 메시지가 쌓이고(보관 4일), 켤 때 한꺼번에 처리된다
if pgrep -f 'python -m sim' > /dev/null 2>&1; then
  echo "WSL에서 simulator가 돌고 있다. pkill -f 'python -m sim' 으로 먼저 끈 뒤 다시 실행한다 (또는 bash infra/step3/stop-step.sh)." >&2
  exit 1
fi

WORKERS=$(ids pending,running worker1 worker2)
if [ -n "$WORKERS" ]; then
  # shellcheck disable=SC2086
  aws ec2 stop-instances --instance-ids $WORKERS > /dev/null
  # shellcheck disable=SC2086
  aws ec2 wait instance-stopped --instance-ids $WORKERS
  echo "stopped: worker1 · worker2"
fi

CP=$(ids pending,running cp)
if [ -n "$CP" ]; then
  # shellcheck disable=SC2086
  aws ec2 stop-instances --instance-ids $CP > /dev/null
  # shellcheck disable=SC2086
  aws ec2 wait instance-stopped --instance-ids $CP
  echo "stopped: cp"
fi
