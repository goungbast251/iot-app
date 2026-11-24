#!/usr/bin/env bash
# step4 EKS 상태와 시간당 요금이 나가는 자원 한눈에 보기 (아무것도 바꾸지 않는다)
#   클러스터 · 노드 · NAT 게이트웨이 · 탄력적 IP · 로드밸런서 · EBS(PV)
# 실행: bash infra/step4/eks/status.sh   (레포 맨 위, WSL)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"
row() { printf '%-22s %s\n' "$1" "$2"; }

say "클러스터"
cs=$(aws eks describe-cluster --name "$CLUSTER" --query 'cluster.[status,version]' --output text 2>/dev/null || echo "없음")
row "$CLUSTER" "$cs"
VPC_ID=$(aws cloudformation describe-stacks --stack-name "$VPC_STACK" \
  --query "Stacks[0].Outputs[?OutputKey=='VpcId'].OutputValue" --output text 2>/dev/null || true)
row "$VPC_STACK" "${VPC_ID:-없음}"

say "시간당 요금이 나가는 자원"
if [ "$cs" != 없음 ]; then
  n=$(k get nodes --no-headers 2>/dev/null | wc -l)
  row "노드 (EC2)" "${n}대  $(k get nodes --no-headers -L node.kubernetes.io/instance-type 2>/dev/null | awk '{printf "%s ", $6}')"
  pv=$(k get pv --no-headers 2>/dev/null | wc -l)
  row "EBS (PV)" "${pv}개"
fi
if [ -n "${VPC_ID:-}" ]; then
  nat=$(aws ec2 describe-nat-gateways --filter "Name=vpc-id,Values=$VPC_ID" "Name=state,Values=available,pending" \
        --query 'length(NatGateways)' --output text)
  row "NAT 게이트웨이" "${nat}개"
  lbs=$(aws elbv2 describe-load-balancers --query "LoadBalancers[?VpcId=='$VPC_ID'].[Type,LoadBalancerName]" --output text)
  row "로드밸런서" "$(echo "$lbs" | grep -c . || true)개 $(echo "$lbs" | tr '\t\n' ': ')"
fi
eip=$(aws ec2 describe-addresses --filters "Name=tag:aws:cloudformation:stack-name,Values=$VPC_STACK" \
      --query 'length(Addresses)' --output text)
row "탄력적 IP (NAT)" "${eip}개"
