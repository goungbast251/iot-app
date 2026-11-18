# shellcheck shell=bash disable=SC2034  # 변수는 이 파일을 source 하는 스크립트가 쓴다
# step3.0 EC2 스크립트 4개(create · stop · start · delete)가 함께 읽는 설정
# 강의 "Kubernetes Core" 01-04 부록 스크립트에서 이름(ORG · PROJECT)과 아래 표시한 곳만 바꿨다
#   직접 실행하지 않는다. 각 스크립트가 source 로 읽는다

export AWS_REGION="${AWS_REGION:-ap-northeast-2}"
AZ="${AWS_REGION}a"

# 자원 이름: {Organization}-{Project}-{capability}-{identity} → iot-step3-vpc, iot-step3-instance-cp ...
ORG="iot"
PROJECT="step3"
PREFIX="$ORG-$PROJECT"
F_ORG="Name=tag:Organization,Values=$ORG"
F_PROJECT="Name=tag:Project,Values=$PROJECT"

# [바꿈] 비밀값은 레포 밖 ~/.iot-step3/ 에만 둔다 (강의는 ~/.ssh/key-k8s-core.pem)
SECRET_DIR="$HOME/.iot-step3"
KEY_NAME="key-iot-step3"
KEY_FILE="$SECRET_DIR/$KEY_NAME.pem"
# [추가] 노드 3대에 이름으로 접속하는 SSH 설정 (create · start 가 공인 IP로 다시 쓴다)
SSH_CONFIG="$SECRET_DIR/ssh_config"

INSTANCE_TYPE="t3.medium"
VOLUME_SIZE=30
AMI_OWNER="792107900819"   # Rocky Enterprise Software Foundation (Rocky Linux 공식 AMI)

NODES=("cp:192.168.56.10" "worker1:192.168.56.11" "worker2:192.168.56.12")

# 자원 태그: Name · Organization · Project
tags() { echo "ResourceType=$1,Tags=[{Key=Name,Value=$2},{Key=Organization,Value=$ORG},{Key=Project,Value=$PROJECT}]"; }

# 이름(cp, worker1 ...)과 상태로 인스턴스 ID 찾기. 예: ids running,pending cp
ids() {
  local states="$1"; shift
  aws ec2 describe-instances \
    --filters "$F_ORG" "$F_PROJECT" \
              "Name=tag:Name,Values=$(printf "$PREFIX-instance-%s," "$@" | sed 's/,$//')" \
              "Name=instance-state-name,Values=$states" \
    --query 'Reservations[].Instances[].InstanceId' --output text
}

# [추가] 지금 내 공인 IP. 못 받아 오면 멈춘다 (빈 값이면 보안 그룹에 "/32"가 들어가 오류)
my_ip() {
  local ip
  ip="$(curl -s --max-time 10 https://checkip.amazonaws.com | tr -d '[:space:]')"
  if ! [[ "$ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "내 공인 IP를 알아내지 못했다 (인터넷 연결 확인). 받은 값: '$ip'" >&2
    return 1
  fi
  echo "$ip/32"
}

# [추가] 노드 표 출력 + ~/.iot-step3/ssh_config 다시 쓰기 (공인 IP는 기동할 때마다 바뀐다)
#   HostKeyAlias: 공인 IP가 바뀌어도 노드 이름으로 호스트 키를 기억 → 기동할 때마다 yes를 다시 묻지 않음
show_nodes() {
  local rows
  # shellcheck disable=SC2016  # 백틱은 셸이 아니라 JMESPath 문법
  rows=$(aws ec2 describe-instances --filters "$F_ORG" "$F_PROJECT" "Name=instance-state-name,Values=running" \
    --query 'sort_by(Reservations[].Instances[], &PrivateIpAddress)[].[Tags[?Key==`Name`]|[0].Value,PrivateIpAddress,PublicIpAddress]' \
    --output text)
  mkdir -p "$SECRET_DIR" && chmod 700 "$SECRET_DIR"
  {
    echo "# $PREFIX 노드 접속 설정. create-cluster.sh · start-cluster.sh 가 자동으로 다시 쓴다 (손으로 고치지 않는다)"
    while read -r full priv pub; do
      [ -z "$full" ] && continue
      printf 'Host %s\n  HostName %s\n  User rocky\n  IdentityFile %s\n  IdentitiesOnly yes\n  HostKeyAlias %s\n\n' \
        "${full##*-}" "$pub" "$KEY_FILE" "$PREFIX-${full##*-}"
    done <<< "$rows"
  } > "$SSH_CONFIG"
  chmod 600 "$SSH_CONFIG"
  printf '%-9s %-15s %s\n' NAME PRIVATE_IP PUBLIC_IP
  while read -r full priv pub; do
    [ -z "$full" ] && continue
    printf '%-9s %-15s %s\n' "${full##*-}" "$priv" "$pub"
  done <<< "$rows"
  echo "SSH 설정: $SSH_CONFIG  →  ssh -F $SSH_CONFIG cp"
}
