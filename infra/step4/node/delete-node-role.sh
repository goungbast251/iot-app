#!/usr/bin/env bash
# step4.0.3 되돌리기: worker에서 노드 역할을 떼고 IAM 역할 · 인스턴스 프로필을 지운다
#   노드의 kubelet 플러그인 설정은 그대로 둔다 (역할이 없으면 ECR 이미지만 못 받고, 다른 이미지에는 영향 없음)
#   평소에는 쓰지 않는다. EC2 클러스터는 개발 · 테스트 환경으로 계속 쓴다
# 실행: bash infra/step4/node/delete-node-role.sh   (레포 맨 위, WSL)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"

read -r -p "worker에서 ECR pull 역할을 떼고 $NODE_ROLE 을 지운다. 계속하려면 delete 입력: " answer
[ "$answer" = "delete" ] || { echo "취소"; exit 1; }

say "1/2 worker에서 떼기"
for n in "${ROLE_NODES[@]}"; do
  id=$(ids pending,running,stopping,stopped "$n")
  assoc=$(aws ec2 describe-iam-instance-profile-associations \
    --filters "Name=instance-id,Values=$id" "Name=state,Values=associating,associated" \
    --query 'IamInstanceProfileAssociations[0].AssociationId' --output text)
  if [ "$assoc" != "None" ]; then
    aws ec2 disassociate-iam-instance-profile --association-id "$assoc" > /dev/null; echo "뗌        $n"
  else
    echo "없음      $n"
  fi
done

say "2/2 인스턴스 프로필 · 역할 지우기"
if aws iam get-instance-profile --instance-profile-name "$NODE_ROLE" > /dev/null 2>&1; then
  aws iam remove-role-from-instance-profile --instance-profile-name "$NODE_ROLE" --role-name "$NODE_ROLE" 2> /dev/null || true
  aws iam delete-instance-profile --instance-profile-name "$NODE_ROLE"; echo "지움      프로필 $NODE_ROLE"
fi
if aws iam get-role --role-name "$NODE_ROLE" > /dev/null 2>&1; then
  aws iam delete-role-policy --role-name "$NODE_ROLE" --policy-name "$NODE_POLICY" 2> /dev/null || true
  aws iam delete-role --role-name "$NODE_ROLE"; echo "지움      역할 $NODE_ROLE"
fi
