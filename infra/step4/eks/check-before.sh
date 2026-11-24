#!/usr/bin/env bash
# step4.1 EKS를 만들기 전 점검 (아무것도 만들지 않는다)
#   1. 도구: aws CLI v2 (Auto Mode 옵션이 있는 버전) · kubectl · helm
#   2. 계정 한도: VPC · 탄력적 IP (EKS VPC가 VPC 1개 · NAT용 탄력적 IP 2개를 더 쓴다)
#   3. 이름 충돌: 같은 이름의 스택 · 클러스터 · IAM 역할이 이미 있는지
# 실행: bash infra/step4/eks/check-before.sh   (레포 맨 위, WSL)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"
row() { printf '%-6s %-30s %s\n' "$1" "$2" "$3"; }
bad=0

say "1/3 도구"
v=$(aws --version 2>&1 | awk '{print $1}' | cut -d/ -f2)
# EKS Auto Mode 옵션(--compute-config 등)은 aws CLI 2.22.0 (2024-12)부터
if [[ "$v" == 2.* ]] && [ "$(printf '%s\n' 2.22.0 "$v" | sort -V | head -n 1)" = 2.22.0 ]; then
  row 됨 "aws CLI $v" "2.22.0 이상 (EKS Auto Mode 옵션 있음)"
else
  row 안됨 "aws CLI $v" "→ aws CLI v2 최신으로 업데이트 (8장)"; bad=1
fi
if command -v kubectl > /dev/null; then
  row 됨 "kubectl" "$(kubectl version --client 2>/dev/null | head -n 1)"
else
  row 없음 "kubectl" "→ bash infra/step4/eks/install-tools.sh"; bad=1
fi
if command -v helm > /dev/null; then
  row 됨 "helm" "$(helm version --short 2>/dev/null)"
else
  row 없음 "helm" "→ bash infra/step4/eks/install-tools.sh"; bad=1
fi

say "2/3 계정 한도 (리전 $AWS_REGION)"
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
echo "계정 $ACCOUNT_ID"
quota() { aws service-quotas get-service-quota --service-code "$1" --quota-code "$2" \
            --query 'Quota.Value' --output text 2>/dev/null | cut -d. -f1 || true; }
vpcs=$(aws ec2 describe-vpcs --query 'length(Vpcs)' --output text)
vq=$(quota vpc L-F678F1CE); vq=${vq:-5}
eips=$(aws ec2 describe-addresses --query 'length(Addresses)' --output text)
eq=$(quota ec2 L-0263D0A3); eq=${eq:-5}
if (( vpcs + 1 <= vq )); then row 됨 "VPC $vpcs / 한도 $vq" "+1 (iot-step4-vpc) 가능"; else row 부족 "VPC $vpcs / 한도 $vq" "+1이 안 된다"; bad=1; fi
if (( eips + 2 <= eq )); then row 됨 "탄력적 IP $eips / 한도 $eq" "+2 (NAT 2개) 가능"; else row 부족 "탄력적 IP $eips / 한도 $eq" "+2가 안 된다"; bad=1; fi

say "3/3 이름 충돌 (있으면 create-eks.sh가 그대로 이어서 쓴다)"
st=$(aws cloudformation describe-stacks --stack-name "$VPC_STACK" --query 'Stacks[0].StackStatus' --output text 2>/dev/null || echo 없음)
row "-" "스택 $VPC_STACK" "$st"
cs=$(aws eks describe-cluster --name "$CLUSTER" --query 'cluster.status' --output text 2>/dev/null || echo 없음)
row "-" "클러스터 $CLUSTER" "$cs"
for r in "$CLUSTER_ROLE" "$NODE_ROLE"; do
  if aws iam get-role --role-name "$r" > /dev/null 2>&1; then row "-" "역할 $r" "있음"; else row "-" "역할 $r" "없음"; fi
done
echo
if [ "$bad" = 0 ]; then echo "점검 통과 → bash infra/step4/eks/create-eks.sh"; else echo "위의 안됨 · 없음 · 부족을 먼저 해결한다 (8장)"; exit 1; fi
