#!/usr/bin/env bash
# step4.1 EKS Auto Mode 클러스터 만들기 (15 ~ 20분)
#   1. IAM 역할 2개: 클러스터 역할(EKS가 노드 · EBS · 로드밸런서 · ENI를 만든다) / 노드 역할(노드가 ECR에서 받는다)
#   2. VPC: EKS 제공 CloudFormation 템플릿 (10.0.0.0/16, 가용 영역 2개, 공용 · 사설 서브넷 2개씩, NAT 2개)
#   3. 클러스터: 사설 서브넷 2개, Auto Mode(노드 · ALB · EBS 내장), 표준 지원(연장 지원 요금 없음)
#   4. WSL kubeconfig (context iot-eks) → kubectl 접속 확인
#   여러 번 실행해도 된다 (있으면 그대로 쓰고 다음 단계로 간다)
# 실행: bash infra/step4/eks/create-eks.sh   (레포 맨 위, WSL)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
echo "계정 $ACCOUNT_ID · 리전 $AWS_REGION · 클러스터 $CLUSTER ($K8S_VERSION)"
T0=$(date +%s)
el() { printf '%dm%02ds' $(( ($(date +%s) - T0) / 60 )) $(( ($(date +%s) - T0) % 60 )); }

# 역할 하나: 없으면 만들고, 관리형 정책을 붙인다
#   AmazonEKSBlockStoragePolicy 는 V2가 있으면 V2를 쓴다 (강의 화면은 V2)
make_role() {
  local role=$1 trust=$2; shift 2
  if aws iam get-role --role-name "$role" > /dev/null 2>&1; then
    echo "있음      $role"
  else
    aws iam create-role --role-name "$role" --assume-role-policy-document "file://$EKS_DIR/$trust" \
      --description "step4.1 EKS Auto Mode" --tags "${TAGS_KV[@]}" > /dev/null
    echo "만듦      $role"
  fi
  local p arn
  for p in "$@"; do
    arn="arn:aws:iam::aws:policy/$p"
    if [ "$p" = AmazonEKSBlockStoragePolicy ] && aws iam get-policy --policy-arn "${arn}V2" > /dev/null 2>&1; then
      arn="${arn}V2"; p="${p}V2"
    fi
    aws iam attach-role-policy --role-name "$role" --policy-arn "$arn"
    echo "          + $p"
  done
}

say "1/4 IAM 역할"
make_role "$CLUSTER_ROLE" cluster-trust.json "${CLUSTER_POLICIES[@]}"
make_role "$NODE_ROLE" node-trust.json "${NODE_POLICIES[@]}"
CLUSTER_ROLE_ARN=$(aws iam get-role --role-name "$CLUSTER_ROLE" --query 'Role.Arn' --output text)
NODE_ROLE_ARN=$(aws iam get-role --role-name "$NODE_ROLE" --query 'Role.Arn' --output text)

say "2/4 VPC 스택 $VPC_STACK (3 ~ 5분)"
st=$(aws cloudformation describe-stacks --stack-name "$VPC_STACK" --query 'Stacks[0].StackStatus' --output text 2>/dev/null || echo NONE)
if [ "$st" = NONE ]; then
  aws cloudformation create-stack --stack-name "$VPC_STACK" --template-url "$VPC_TEMPLATE" \
    --parameters "${VPC_PARAMS[@]}" --tags "${TAGS_KV[@]}" > /dev/null
  echo "만드는 중 ... (NAT 게이트웨이 2개가 가장 오래 걸린다)"
  aws cloudformation wait stack-create-complete --stack-name "$VPC_STACK"
elif [ "$st" != CREATE_COMPLETE ]; then
  echo "스택 상태 $st → 8장 (ROLLBACK_COMPLETE면 스택을 지우고 다시)" >&2; exit 1
fi
VPC_ID=$(aws cloudformation describe-stacks --stack-name "$VPC_STACK" \
  --query "Stacks[0].Outputs[?OutputKey=='VpcId'].OutputValue" --output text)
echo "CREATE_COMPLETE ($(el))  VPC $VPC_ID"
aws ec2 describe-subnets --filters "Name=vpc-id,Values=$VPC_ID" \
  --query "sort_by(Subnets,&CidrBlock)[].[CidrBlock,AvailabilityZone,(Tags[?Key=='kubernetes.io/role/elb']|[0]) && '공용(elb)' || '사설(internal-elb)',SubnetId]" \
  --output text | awk '{printf "  %-15s %-17s %-18s %s\n", $1, $2, $3, $4}'
PRIVATE_SUBNETS=$(aws ec2 describe-subnets \
  --filters "Name=vpc-id,Values=$VPC_ID" "Name=tag-key,Values=kubernetes.io/role/internal-elb" \
  --query 'Subnets[].SubnetId' --output text | tr '\t' ',')

say "3/4 클러스터 $CLUSTER (10 ~ 15분)"
cs=$(aws eks describe-cluster --name "$CLUSTER" --query 'cluster.status' --output text 2>/dev/null || echo NONE)
if [ "$cs" = NONE ]; then
  aws eks create-cluster --name "$CLUSTER" --kubernetes-version "$K8S_VERSION" \
    --role-arn "$CLUSTER_ROLE_ARN" \
    --resources-vpc-config "subnetIds=$PRIVATE_SUBNETS,endpointPublicAccess=true,endpointPrivateAccess=true" \
    --compute-config "{\"enabled\":true,\"nodeRoleArn\":\"$NODE_ROLE_ARN\",\"nodePools\":[\"general-purpose\",\"system\"]}" \
    --kubernetes-network-config '{"elasticLoadBalancing":{"enabled":true}}' \
    --storage-config '{"blockStorage":{"enabled":true}}' \
    --access-config authenticationMode=API \
    --no-bootstrap-self-managed-addons \
    --upgrade-policy supportType=STANDARD \
    --tags "$TAGS_MAP" > /dev/null
  echo "만드는 중 ..."
fi
while :; do
  cs=$(aws eks describe-cluster --name "$CLUSTER" --query 'cluster.status' --output text)
  [ "$cs" = ACTIVE ] && break
  [ "$cs" = FAILED ] && { echo "클러스터 FAILED → 8장" >&2; exit 1; }
  printf '  %s  %s\n' "$(el)" "$cs"; sleep 60
done
aws eks describe-cluster --name "$CLUSTER" --query "cluster.{status:status,version:version,autoMode:computeConfig.enabled,nodePools:join(',',computeConfig.nodePools),alb:kubernetesNetworkConfig.elasticLoadBalancing.enabled,ebs:storageConfig.blockStorage.enabled,support:upgradePolicy.supportType}" --output table
echo "ACTIVE ($(el))"

say "4/4 WSL kubeconfig (context $CTX) → 접속 확인"
aws eks update-kubeconfig --name "$CLUSTER" --alias "$CTX" > /dev/null
echo "context   $CTX ($(kubectl config view -o jsonpath="{.contexts[?(@.name=='$CTX')].context.cluster}"))"
k get nodes
k get pods -A
k get nodepools 2>/dev/null || true
echo
echo "끝 ($(el)). 노드가 없거나 1대여도 정상이다 → 6장 node-test.sh 에서 노드가 생기는 것을 본다"
