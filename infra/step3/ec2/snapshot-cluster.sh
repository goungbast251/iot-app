#!/usr/bin/env bash
# [추가] 노드 3대의 디스크(EBS) 스냅샷 만들기 · 보기 · 지우기 (강의의 vagrant snapshot 대신)
#
# 실행 (레포 맨 위에서):
#   bash infra/step3/ec2/snapshot-cluster.sh save clean      # 이름 clean으로 3대 스냅샷 (노드를 먼저 정지)
#   bash infra/step3/ec2/snapshot-cluster.sh list            # 만든 스냅샷 보기
#   bash infra/step3/ec2/snapshot-cluster.sh delete clean    # clean 스냅샷 3개 지우기
#
# 되돌리기는 이 스크립트에 넣지 않았다. 필요하면 콘솔에서 인스턴스마다 "루트 볼륨 교체"(스냅샷 선택)를 쓴다
#
# 스냅샷은 지울 때까지 요금이 나간다. delete-cluster.sh 가 iot-step3 스냅샷도 함께 지운다
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"

ACTION="${1:-list}"
LABEL="${2:-}"

# 노드 이름 → 루트 볼륨 ID
volume_of() {
  aws ec2 describe-instances --filters "$F_ORG" "$F_PROJECT" "Name=tag:Name,Values=$PREFIX-instance-$1" \
    "Name=instance-state-name,Values=pending,running,stopping,stopped" \
    --query 'Reservations[0].Instances[0].BlockDeviceMappings[0].Ebs.VolumeId' --output text
}

case "$ACTION" in
  save)
    [ -n "$LABEL" ] || { echo "스냅샷 이름을 준다: save clean" >&2; exit 1; }
    RUNNING=$(ids pending,running cp worker1 worker2)
    if [ -n "$RUNNING" ]; then
      echo "켜진 노드가 있다. 디스크가 쓰는 중이면 스냅샷이 어긋날 수 있으므로 먼저 stop-cluster.sh 로 정지한다." >&2
      exit 1
    fi
    SNAPS=()
    for node in "${NODES[@]}"; do
      name="${node%%:*}"
      vol=$(volume_of "$name")
      snap=$(aws ec2 create-snapshot --volume-id "$vol" --description "$PREFIX $name $LABEL" \
        --tag-specifications "$(tags snapshot "$PREFIX-snapshot-$name-$LABEL")" \
        --query SnapshotId --output text)
      aws ec2 create-tags --resources "$snap" --tags "Key=Label,Value=$LABEL" "Key=Node,Value=$name"
      echo "snapshot: $name $LABEL → $snap"
      SNAPS+=("$snap")
    done
    aws ec2 wait snapshot-completed --snapshot-ids "${SNAPS[@]}"
    echo "완료: 3개 completed"
    ;;
  list)
    # shellcheck disable=SC2016  # 백틱은 JMESPath 문법
    aws ec2 describe-snapshots --owner-ids self --filters "$F_ORG" "$F_PROJECT" \
      --query 'sort_by(Snapshots,&StartTime)[].[Tags[?Key==`Node`]|[0].Value,Tags[?Key==`Label`]|[0].Value,SnapshotId,State,StartTime]' \
      --output table
    ;;
  delete)
    [ -n "$LABEL" ] || { echo "지울 스냅샷 이름을 준다: delete clean" >&2; exit 1; }
    for snap in $(aws ec2 describe-snapshots --owner-ids self \
        --filters "$F_ORG" "$F_PROJECT" "Name=tag:Label,Values=$LABEL" --query 'Snapshots[].SnapshotId' --output text); do
      aws ec2 delete-snapshot --snapshot-id "$snap" && echo "deleted: $snap"
    done
    ;;
  *)
    echo "사용: $0 save {이름} | list | delete {이름}" >&2; exit 1 ;;
esac
