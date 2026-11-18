#!/usr/bin/env bash
# step3.0 클러스터 노드 만들기 (AWS EC2): cp · worker1 · worker2
#
# VPC 192.168.0.0/16, 퍼블릭 서브넷 192.168.56.0/24, 사설 IP .10 · .11 · .12 고정
# Rocky Linux 9 공식 AMI(x86_64), t3.medium, 루트 볼륨 30GB gp3
# 자원 이름 iot-step3-*, 태그 Name · Organization=iot · Project=step3
#
# 강의(01-04 부록) create-cluster.sh 와 다른 곳은 [바꿈] · [추가] 로 표시했다
# 실행: bash infra/step3/ec2/create-cluster.sh   (레포 맨 위에서)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"

# 같은 Organization · Project 태그의 VPC가 있으면 중단한다 (두 번 실행해도 자원이 두 벌 생기지 않게)
if [ "$(aws ec2 describe-vpcs --filters "$F_ORG" "$F_PROJECT" --query 'length(Vpcs)' --output text)" != "0" ]; then
  echo "이미 $PREFIX 자원이 있다. delete-cluster.sh 로 정리한 뒤 다시 실행한다." >&2
  exit 1
fi

MY_IP="$(my_ip)"

AMI_ID=$(aws ec2 describe-images --owners "$AMI_OWNER" \
  --filters "Name=name,Values=Rocky-9-EC2-Base-9.*" "Name=architecture,Values=x86_64" \
  --query 'sort_by(Images,&CreationDate)[-1].ImageId' --output text)
echo "AMI: $AMI_ID"

# 네트워크
VPC_ID=$(aws ec2 create-vpc --cidr-block 192.168.0.0/16 \
  --tag-specifications "$(tags vpc "$PREFIX-vpc")" --query Vpc.VpcId --output text)
aws ec2 modify-vpc-attribute --vpc-id "$VPC_ID" --enable-dns-hostnames
echo "VPC: $VPC_ID"

IGW_ID=$(aws ec2 create-internet-gateway \
  --tag-specifications "$(tags internet-gateway "$PREFIX-igw")" \
  --query InternetGateway.InternetGatewayId --output text)
aws ec2 attach-internet-gateway --internet-gateway-id "$IGW_ID" --vpc-id "$VPC_ID"
echo "IGW: $IGW_ID"

SUBNET_ID=$(aws ec2 create-subnet --vpc-id "$VPC_ID" --cidr-block 192.168.56.0/24 \
  --availability-zone "$AZ" \
  --tag-specifications "$(tags subnet "$PREFIX-subnet-public-a")" \
  --query Subnet.SubnetId --output text)
aws ec2 modify-subnet-attribute --subnet-id "$SUBNET_ID" --map-public-ip-on-launch
echo "Subnet: $SUBNET_ID"

RTB_ID=$(aws ec2 create-route-table --vpc-id "$VPC_ID" \
  --tag-specifications "$(tags route-table "$PREFIX-rtb-public")" \
  --query RouteTable.RouteTableId --output text)
aws ec2 create-route --route-table-id "$RTB_ID" --destination-cidr-block 0.0.0.0/0 \
  --gateway-id "$IGW_ID" > /dev/null
aws ec2 associate-route-table --route-table-id "$RTB_ID" --subnet-id "$SUBNET_ID" > /dev/null
echo "Route table: $RTB_ID"

# 보안 그룹: 노드 간 모든 트래픽, 내 IP에서 SSH(22)와 NodePort(30000-32767)
#   IpProtocol=-1 = 모든 프로토콜. Calico IPIP는 TCP · UDP가 아니라 IP 프로토콜 4라서 "모든 TCP"로는 Pod 통신이 안 된다
SG_ID=$(aws ec2 create-security-group --vpc-id "$VPC_ID" --group-name "$PREFIX-sg-node" \
  --description "IoT step3 Kubernetes nodes" \
  --tag-specifications "$(tags security-group "$PREFIX-sg-node")" \
  --query GroupId --output text)
aws ec2 authorize-security-group-ingress --group-id "$SG_ID" \
  --ip-permissions "IpProtocol=-1,UserIdGroupPairs=[{GroupId=$SG_ID}]" > /dev/null
aws ec2 authorize-security-group-ingress --group-id "$SG_ID" \
  --ip-permissions "IpProtocol=tcp,FromPort=22,ToPort=22,IpRanges=[{CidrIp=$MY_IP}]" \
                   "IpProtocol=tcp,FromPort=30000,ToPort=32767,IpRanges=[{CidrIp=$MY_IP}]" > /dev/null
echo "Security group: $SG_ID (SSH · NodePort 허용: $MY_IP)"

# 키 페어: 없으면 만들고 개인 키를 ~/.iot-step3/ 에 저장한다 [바꿈: 강의는 ~/.ssh/]
if ! aws ec2 describe-key-pairs --key-names "$KEY_NAME" > /dev/null 2>&1; then
  mkdir -p "$SECRET_DIR" && chmod 700 "$SECRET_DIR"
  rm -f "$KEY_FILE"   # AWS에 없는 키의 남은 로컬 파일
  aws ec2 create-key-pair --key-name "$KEY_NAME" --key-type ed25519 \
    --tag-specifications "$(tags key-pair "$KEY_NAME")" \
    --query KeyMaterial --output text > "$KEY_FILE"
  chmod 400 "$KEY_FILE"
  echo "Key pair: $KEY_NAME → $KEY_FILE"
fi

# 인스턴스: 사설 IP 고정, cloud-init으로 호스트명 지정
#   [추가] DeleteOnTermination=true: 인스턴스를 지우면 디스크도 함께 지운다 (요금이 남지 않게)
#   [추가] --metadata-options: IMDSv2만 허용(토큰 필수) + 홉 제한 1
#          → Pod(컨테이너)에서는 노드의 메타데이터(169.254.169.254)에 닿지 않는다
#          인스턴스 프로필(IAM 역할)은 붙이지 않는다: Pod의 AWS 권한은 워크로드별 IAM 사용자 키(Secret)로만
for node in "${NODES[@]}"; do
  name="${node%%:*}"; ip="${node##*:}"
  aws ec2 run-instances --image-id "$AMI_ID" --instance-type "$INSTANCE_TYPE" \
    --key-name "$KEY_NAME" --subnet-id "$SUBNET_ID" --private-ip-address "$ip" \
    --security-group-ids "$SG_ID" \
    --block-device-mappings "DeviceName=/dev/sda1,Ebs={VolumeSize=$VOLUME_SIZE,VolumeType=gp3,DeleteOnTermination=true}" \
    --metadata-options "HttpEndpoint=enabled,HttpTokens=required,HttpPutResponseHopLimit=1" \
    --user-data "$(printf '#cloud-config\nhostname: %s\nfqdn: %s\n' "$name" "$name")" \
    --tag-specifications "$(tags instance "$PREFIX-instance-$name")" "$(tags volume "$PREFIX-volume-$name")" \
    --query 'Instances[0].InstanceId' --output text > /dev/null
  echo "Instance: $name ($ip)"
done

IDS=$(ids pending,running cp worker1 worker2)
# shellcheck disable=SC2086  # ID 여러 개를 공백으로 나눠 넘긴다
aws ec2 wait instance-running --instance-ids $IDS

show_nodes
