# shellcheck shell=bash disable=SC2034  # 변수는 이 파일을 source 하는 스크립트가 쓴다
# step4 EKS 스크립트가 함께 읽는 설정. 직접 실행하지 않는다
#   4.1: check-before.sh · install-tools.sh · create-eks.sh · node-test.sh · status.sh
#   4.2: setup-storage.sh · setup-gateway.sh · create-app-config.sh · create-pod-identity.sh
#        pod-identity-test.sh · check-cluster.sh
#   4.3: deploy.sh · alb-check.sh · verify-eks.sh (chart 값 · 함수는 ../deploy/env.sh 도 함께 읽는다)
#   4.4: create-endpoints.sh · endpoint-check.sh · data-check.sh · replace-test.sh
#   4.5: create-secret.sh · secret-check.sh
#   4.6: zone-check.sh · failover-test.sh
#   4.7: setup-metrics.sh · hpa-test.sh
#   4.8: create-cert.sh · domain-check.sh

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

# 4.2 클러스터 기본 설정
NS="iot"                      # 앱 namespace (chart 릴리스도 여기에)
SC_NAME="ebs"                 # StorageClass (기본 클래스로 표시, chart 밖)
GATEWAY_CLASS="eks"           # GatewayClass (클러스터 단위라 chart 밖)
GATEWAY_CONTROLLER="eks.amazonaws.com/gateway-alb"
# Pod Identity: AWS를 부르는 앱만 (verify = MQTT 인증서 + HTTP, web = nginx → 연결하지 않는다)
POD_ID_APPS=(sensor-worker dashboard-api)
app_role() { echo "iot-step4-$1-role"; }
STEP3_IAM_DIR="$EKS_DIR/../../step3/aws/iam"   # 권한 = step3 정책 그대로 (최소 권한)
STEP3_STATE="$HOME/.iot-step3"                 # 인증서 · 계정 값 (step3.5 create-resources.sh 가 만듦)
AWS_CLI_IMAGE="public.ecr.aws/aws-cli/aws-cli:2.40.3"   # 강의 lab과 같은 이미지 (Pod Identity는 2.15.0 이상)

# 4.3 배포와 ALB 노출
GATEWAY_NAME="iot-gw"          # chart gateway.name (EC2와 같은 이름)
ALB_CONFIG="iot-lb"            # chart gateway.alb.configName (LoadBalancerConfiguration)
MYIP_URL="https://checkip.amazonaws.com"   # 내 공인 IP (ALB 허용 IP에 넣는다)

# 4.4 데이터 유지
DDB_ENDPOINT_NAME="iot-step4-dynamodb"                 # 게이트웨이 엔드포인트 Name 태그
DDB_SERVICE="com.amazonaws.$AWS_REGION.dynamodb"       # 엔드포인트 서비스 이름 = prefix list 이름
DDB_ENDPOINT_POLICY="$EKS_DIR/dynamodb-endpoint-policy.json"   # iot_* 테이블만 + 시험 Pod 거부
EP_DENY_POD="ep-deny-test"     # 엔드포인트 정책이 거부하는 Pod 이름 (Pod Identity 세션 태그 kubernetes-pod-name)
EP_ALLOW_POD="ep-allow-test"   # 같은 SA · 같은 역할, 이름만 다르다 → 성공
DATA_TABLES=(iot_thresholds iot_sensor_state iot_anomalies iot_alert_history)   # TTL 없는 테이블 (건수가 저절로 줄지 않는다)
DATA_DIR="$HOME/.iot-step4"    # data-check.sh 기록 (data-<이름>.txt)
PVC_NAME="verify-results"      # verify 결과 PVC (4.2, chart 밖)

# 4.5 Secrets Manager (verify 인증서)
VERIFY_SECRET_ID="iot/verify-device-cert"   # JSON 키 ca · cert · key (chart verify.secretsManager.secretId 와 같다)
VERIFY_SA="verify"                          # chart verify Job의 SA
VERIFY_POLICY="$EKS_DIR/verify-secret-policy.json"   # 이 비밀 하나만 GetSecretValue
K8S_CERT_SECRET="iot-device-cert"           # 4.2에서 만든 K8s Secret (4.5에서 지운다)
sm_exists() { aws secretsmanager describe-secret --secret-id "$VERIFY_SECRET_ID" > /dev/null 2>&1; }

# 4.6 가용 영역 분산 · 노드가 빠져도 요청 실패 0
ZONES=(ap-northeast-2a ap-northeast-2b)     # 4.1 VPC 사설 서브넷 2개
FAILOVER_ZONE="ap-northeast-2a"            # failover-test.sh 기본: 이 영역의 노드 하나를 지운다 (EBS verify-results 는 2b)
LOAD_PATHS=(/ /api/thresholds)             # WSL → ALB 로 계속 부를 경로 (web · dashboard-api)
LOAD_GAP=0.2                               # 경로마다 요청 간격(초) → 경로 2개 = 초당 약 10번

# 4.7 자동 확장 (dashboard-api HPA + Auto Mode 노드)
METRICS_ADDON="metrics-server"             # EKS 추가 기능 (커뮤니티). kubectl top · HPA 의 CPU 사용량
HPA_APP="dashboard-api"                    # chart hpa.dashboardApi (CPU 60%, 2 ~ 10개)
LOAD_JOB="load-dashboard"                  # 부하 Job: 클러스터 안에서 Service로 직접 (ALB · 허용 IP와 관계없음)
LOAD_URL="http://dashboard-api.iot.svc:8000/api/thresholds"
LOAD_PODS=${LOAD_PODS:-4}                  # 부하 Pod 수
LOAD_THREADS=${LOAD_THREADS:-8}            # Pod마다 동시에 보내는 요청 수
LOAD_SECONDS=${LOAD_SECONDS:-480}          # 부하 시간 (8분)

# 4.8 도메인 · HTTPS (가비아 DNS, ACM)
DOMAIN="iot.doloop.cloud"                 # chart gateway.alb.https.host 와 같다
PUBLIC_URL="https://$DOMAIN"
ALB_SOURCE="all"                          # ALB 허용: all = 0.0.0.0/0 (4.8부터) · mine = 내 IP + NAT 2개 (4.3 ~ 4.7)
cert_arn() {      # DOMAIN의 ISSUED ACM 인증서 ARN (없으면 빈 줄)
  # shellcheck disable=SC2016  # 백틱은 JMESPath
  aws acm list-certificates --certificate-statuses ISSUED \
    --query "CertificateSummaryList[?DomainName=='$DOMAIN'].CertificateArn | [0]" --output text | sed 's/^None$//'
}
app_url() {       # 앱 입구: Gateway에 https 리스너가 있으면 https://도메인, 없으면 http://ALB 주소
  local p a
  p=$(k get gateway "$GATEWAY_NAME" -n "$NS" -o jsonpath='{.spec.listeners[?(@.name=="https")].port}' 2>/dev/null || true)
  if [ "$p" = 443 ]; then echo "$PUBLIC_URL"; return; fi
  a=$(k get gateway "$GATEWAY_NAME" -n "$NS" -o jsonpath='{.status.addresses[0].value}' 2>/dev/null || true)
  [ -n "$a" ] && echo "http://$a"
}

say() { printf '\n== %s\n' "$*"; }
k() { kubectl --context "$CTX" "$@"; }
