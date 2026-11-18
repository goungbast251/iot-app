#!/usr/bin/env bash
# step3.0 클러스터 삭제: Organization=iot · Project=step3 태그 자원을 생성의 역순으로 지운다
#   인스턴스를 먼저 지워야 보안 그룹 · 서브넷을, 서브넷 · 인터넷 게이트웨이를 지워야 VPC를 지울 수 있다
#   되돌릴 수 없다. step3를 모두 마친 뒤(3.14) 실행한다
# 실행: bash infra/step3/ec2/delete-cluster.sh   (레포 맨 위에서)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"

# [추가] 실수로 실행하는 것을 막는다
read -r -p "$PREFIX 의 EC2 3대 · 디스크 · 스냅샷 · 네트워크 · 키 페어를 모두 지운다. 계속하려면 delete 입력: " answer
[ "$answer" = "delete" ] || { echo "취소"; exit 1; }

IDS=$(aws ec2 describe-instances --filters "$F_ORG" "$F_PROJECT" \
  "Name=instance-state-name,Values=pending,running,stopping,stopped" \
  --query 'Reservations[].Instances[].InstanceId' --output text)
if [ -n "$IDS" ]; then
  # shellcheck disable=SC2086
  aws ec2 terminate-instances --instance-ids $IDS > /dev/null
  # shellcheck disable=SC2086
  aws ec2 wait instance-terminated --instance-ids $IDS
  echo "terminated: $IDS"
fi

# [추가] snapshot-cluster.sh 로 만든 스냅샷 (지울 때까지 요금이 나간다)
for SNAP in $(aws ec2 describe-snapshots --owner-ids self --filters "$F_ORG" "$F_PROJECT" --query 'Snapshots[].SnapshotId' --output text); do
  aws ec2 delete-snapshot --snapshot-id "$SNAP" && echo "deleted: $SNAP"
done

for SG in $(aws ec2 describe-security-groups --filters "$F_ORG" "$F_PROJECT" --query 'SecurityGroups[].GroupId' --output text); do
  aws ec2 delete-security-group --group-id "$SG" > /dev/null && echo "deleted: $SG"
done

for RTB in $(aws ec2 describe-route-tables --filters "$F_ORG" "$F_PROJECT" --query 'RouteTables[].RouteTableId' --output text); do
  for ASSOC in $(aws ec2 describe-route-tables --route-table-ids "$RTB" \
      --query 'RouteTables[0].Associations[?!Main].RouteTableAssociationId' --output text); do
    aws ec2 disassociate-route-table --association-id "$ASSOC"
  done
  aws ec2 delete-route-table --route-table-id "$RTB" && echo "deleted: $RTB"
done

for SUBNET in $(aws ec2 describe-subnets --filters "$F_ORG" "$F_PROJECT" --query 'Subnets[].SubnetId' --output text); do
  aws ec2 delete-subnet --subnet-id "$SUBNET" && echo "deleted: $SUBNET"
done

for VPC in $(aws ec2 describe-vpcs --filters "$F_ORG" "$F_PROJECT" --query 'Vpcs[].VpcId' --output text); do
  for IGW in $(aws ec2 describe-internet-gateways --filters "Name=attachment.vpc-id,Values=$VPC" \
      --query 'InternetGateways[].InternetGatewayId' --output text); do
    aws ec2 detach-internet-gateway --internet-gateway-id "$IGW" --vpc-id "$VPC"
    aws ec2 delete-internet-gateway --internet-gateway-id "$IGW" && echo "deleted: $IGW"
  done
  aws ec2 delete-vpc --vpc-id "$VPC" && echo "deleted: $VPC"
done

if aws ec2 describe-key-pairs --key-names "$KEY_NAME" > /dev/null 2>&1; then
  aws ec2 delete-key-pair --key-name "$KEY_NAME" > /dev/null && echo "deleted: key pair $KEY_NAME"
fi
# AWS 키 페어가 없으면 로컬 개인 키도 쓸 수 없으므로 함께 지운다. ssh_config도 함께
for f in "$KEY_FILE" "$SSH_CONFIG"; do
  if [ -f "$f" ]; then rm -f "$f" && echo "deleted: $f"; fi
done

# [추가] 남은 자원 확인 (고아 자원 0)
echo "== 남은 $PREFIX 자원 (모두 0이면 끝)"
left() { printf '%-18s %s\n' "$1" "$(aws ec2 "describe-$1" --filters "$F_ORG" "$F_PROJECT" --query "$2" --output text)"; }
left instances         "length(Reservations[].Instances[?State.Name!='terminated'][])"
left volumes           "length(Volumes)"
left security-groups   "length(SecurityGroups)"
left subnets           "length(Subnets)"
left route-tables      "length(RouteTables)"
left internet-gateways "length(InternetGateways)"
left vpcs              "length(Vpcs)"
printf '%-18s %s\n' snapshots "$(aws ec2 describe-snapshots --owner-ids self --filters "$F_ORG" "$F_PROJECT" --query 'length(Snapshots)' --output text)"
