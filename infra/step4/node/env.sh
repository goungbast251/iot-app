# shellcheck shell=bash disable=SC2034  # 변수는 이 파일을 source 하는 스크립트가 쓴다
# step4.0.3 노드 → ECR pull 스크립트가 함께 읽는 설정
#   직접 실행하지 않는다. 각 스크립트가 source 로 읽는다
#   EC2 찾기(ids)는 step3 설정을 그대로 쓴다 (노드는 step3에서 만든 iot-step3-instance-*)
# shellcheck source=../../step3/ec2/env.sh disable=SC1091
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../step3/ec2/env.sh"
export AWS_DEFAULT_REGION="$AWS_REGION"
export AWS_PAGER=""

# 노드 역할 (step4 이름 · 태그)
NODE_ROLE="iot-step4-node-ecr-role"        # IAM 역할 = 인스턴스 프로필 이름
NODE_POLICY="iot-step4-node-ecr-pull"      # 역할 안 인라인 정책 이름
STEP4_TAGS=("Key=Organization,Value=iot" "Key=Project,Value=step4")
# 역할을 붙일 노드: 앱 Pod가 도는 worker만 (cp는 taint로 앱 Pod가 안 뜬다)
ROLE_NODES=(worker1 worker2)

# kubelet 이미지 자격 증명 플러그인 (kubernetes/cloud-provider-aws)
#   kubelet 1.36.5와 같은 minor. 바이너리와 .sha256을 artifacts.k8s.io에서 받는다
ECP_VERSION="${ECP_VERSION:-v1.36.2}"

NODE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

say() { printf '\n== %s\n' "$*"; }
