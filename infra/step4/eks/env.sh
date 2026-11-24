# shellcheck shell=bash disable=SC2034  # 변수는 이 파일을 source 하는 스크립트가 쓴다
# step4 EKS 스크립트가 함께 읽는 설정. 직접 실행하지 않는다
#   4.1: check-before.sh · install-tools.sh · create-eks.sh · node-test.sh · status.sh

export AWS_REGION="${AWS_REGION:-ap-northeast-2}"
export AWS_DEFAULT_REGION="$AWS_REGION"
export AWS_PAGER=""

ORG="iot"
PROJECT="step4"
TAGS_KV=("Key=Organization,Value=$ORG" "Key=Project,Value=$PROJECT")
TAGS_MAP="Organization=$ORG,Project=$PROJECT"

EKS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# 클러스터 (EKS Auto Mode)
CLUSTER="iot-eks"
K8S_VERSION="1.36"            # step3 kubeadm 클러스터와 같은 버전
CTX="iot-eks"                 # WSL kubeconfig 의 context 이름 (EC2 클러스터는 ssh cp 로만 쓴다)

# VPC: EKS가 제공하는 CloudFormation 템플릿 (가용 영역 2개 · 공용/사설 서브넷 2개씩 · NAT 2개)
VPC_STACK="iot-step4-vpc"
VPC_TEMPLATE="https://s3.us-west-2.amazonaws.com/amazon-eks/cloudformation/2020-10-29/amazon-eks-vpc-private-subnets.yaml"
#   step3 VPC가 192.168.0.0/16 (템플릿 기본값과 같다) → EKS는 10.0.0.0/16 으로 나눈다
VPC_PARAMS=(
  "ParameterKey=VpcBlock,ParameterValue=10.0.0.0/16"
  "ParameterKey=PublicSubnet01Block,ParameterValue=10.0.0.0/18"
  "ParameterKey=PublicSubnet02Block,ParameterValue=10.0.64.0/18"
  "ParameterKey=PrivateSubnet01Block,ParameterValue=10.0.128.0/18"
  "ParameterKey=PrivateSubnet02Block,ParameterValue=10.0.192.0/18"
)

# IAM 역할 (이름 규칙 iot- 접두사. 강의의 AmazonEKSAuto* 와 같은 정책, 이름만 우리 규칙)
CLUSTER_ROLE="iot-step4-eks-cluster-role"
NODE_ROLE="iot-step4-eks-node-role"
CLUSTER_POLICIES=(AmazonEKSClusterPolicy AmazonEKSComputePolicy AmazonEKSBlockStoragePolicy
                  AmazonEKSLoadBalancingPolicy AmazonEKSNetworkingPolicy)
NODE_POLICIES=(AmazonEKSWorkerNodeMinimalPolicy AmazonEC2ContainerRegistryPullOnly)

# WSL 도구 (sudo 없이 ~/.local/bin)
BIN_DIR="$HOME/.local/bin"
HELM_VERSION="v4.3.1"         # cp와 같은 버전 (3.13)

say() { printf '\n== %s\n' "$*"; }
k() { kubectl --context "$CTX" "$@"; }
