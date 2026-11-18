# step3.0 따라 하기: 클라우드 VM 준비 (EC2 3대)

step2.4까지는 내 노트북(WSL) 안에서 Docker로 모든 것을 띄웠다. step3에서는 **AWS EC2 3대 위에 Kubernetes를 직접 설치**하고(kubeadm), 앱을 그 위에 올린다. step3.0은 그 첫 단계로, Kubernetes를 설치할 **빈 서버 3대**(cp · worker1 · worker2)와 그 서버들이 놓일 **네트워크**를 만든다.

이번 단계에서는 Kubernetes를 설치하지 않는다. 서버를 만들고, 접속하고, 서로 통신되는지만 확인한다.

| 노드 | 역할 (3.2 · 3.3에서 정함) | 사설 IP (고정) | 공인 IP |
| --- | --- | --- | --- |
| `cp` | Control Plane (클러스터의 두뇌) | `192.168.56.10` | AWS가 줌, 기동할 때마다 바뀜 |
| `worker1` | 앱 Pod가 도는 노드 | `192.168.56.11` | 위와 같음 |
| `worker2` | 앱 Pod가 도는 노드 | `192.168.56.12` | 위와 같음 |

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. 고쳐 쓸 곳은 `{ }`로 표시한 곳뿐이다.
- 상자마다 **"이렇게 보이면 성공"** 출력이 있다. 내 화면과 같으면 다음으로 넘어간다.
- 다르면 그 자리에서 멈추고 [11. 문제 해결](#11-문제-해결)에서 같은 증상을 찾는다.

> **이 문서의 출력은 아직 실제 AWS 결과가 아니다.** 스크립트 4개는 2026-11-18에 가짜 AWS(moto)로 만들기 → 정지 → 기동 → 삭제까지 돌려 확인했고, 노드 안의 출력은 참고 강의 "Kubernetes Core" 01-04 부록의 출력 예다. 실제로 실행한 뒤 화면 그림과 함께 바꿔 넣는다.<br />
> ID(`vpc-...`, `i-...`), 공인 IP, 시간은 내 화면과 다르다. **모양과 굵은 글자**가 같으면 성공이다.<br />
> 터미널은 WSL Ubuntu 하나(T1)면 된다. 레포 위치는 지금까지와 같은 `~/iot-cloud/iot-app`.

---

## 목차

- 0. 시작 전에
- 1. 왜 하나
- 2. 무엇을 만드나
- 3. 스크립트 읽기
- 4. 코드 받기
- 5. 노드 3대 만들기
- 6. 이름으로 접속하게 하기
- 7. 노드 확인
- 8. 정지 · 기동
- 9. 비용
- 10. 삭제 (step3를 모두 마친 뒤)
- 11. 문제 해결
- 12. 결과 요약

---

## 0. 시작 전에

### 0.1 필요한 것

| 항목 | 확인 명령 | 이렇게 나오면 됨 |
| --- | --- | --- |
| AWS CLI v2 | `aws --version` | `aws-cli/2.` 로 시작 |
| 자격 증명 | `aws sts get-caller-identity --query Arn --output text` | `arn:aws:iam::{계정 ID}:user/{IAM 사용자}` |
| 리전 | `aws configure get region` | `ap-northeast-2` |
| SSH 클라이언트 | `ssh -V` | `OpenSSH_` 로 시작 |

AWS CLI가 없거나 자격 증명이 비어 있으면 iot-infra 레포의 `scripts/install-tools.sh`로 설치하고 `aws configure`로 넣는다 (11/11에 한 것과 같다).

### 0.2 사용 범위 확인

운영자 규칙상 **11/18은 EC2 · 보안 그룹 · 키 페어 · EBS까지**, 11/19부터 모든 서비스를 쓸 수 있다. 이 단계는 그 밖에 **VPC · 서브넷 · 인터넷 게이트웨이 · 라우팅 테이블**도 만든다 (EC2 콘솔 안에 있지만 "VPC" 기능이다). 11/18에 실행한다면 운영자에게 VPC 생성도 되는지 먼저 확인한다. 11/19 이후라면 그대로 진행한다.

### 0.3 이번에 만드는 것의 이름 규칙

모든 자원 이름은 `iot-step3-<종류>-<이름>`이고, 태그 3개(`Name`, `Organization=iot`, `Project=step3`)가 붙는다. 정지 · 기동 · 삭제 스크립트는 **`Organization`과 `Project` 태그**로 자원을 찾으므로, 콘솔에서 태그를 지우거나 바꾸지 않는다.

---

## 1. 왜 하나

step2.4까지는 AWS 서비스(SQS · DynamoDB · SNS · IoT Core)를 흉내 내는 컨테이너(elasticmq · dynamodb-local · moto · mosquitto)를 썼다. step3부터는 **진짜 AWS 서비스**를 쓰고, 앱은 **Kubernetes** 위에서 돈다.

Kubernetes를 직접 설치하려면 리눅스 서버가 여러 대 필요하다. 노트북 안에 VM 3대(8.5GB 이상의 메모리)를 띄우는 대신 AWS EC2에 3대를 만든다.

| | step2.4 | step3 |
| --- | --- | --- |
| 앱이 도는 곳 | 내 노트북 WSL의 Docker | **EC2 3대 위 Kubernetes** |
| 띄우는 방법 | `docker compose up` | `kubectl apply` → Helm → Kustomize (3.6 ~ 3.13) |
| AWS 서비스 | 흉내 내는 컨테이너 4개 | **실제 AWS** (3.5에서 만듦) |
| simulator | Compose 안의 컨테이너 | **WSL에서 그대로** (IoT Core에 접속) |

사설 IP를 참고 강의와 같은 `192.168.56.10 ~ .12`로 고정하므로, 3.1 이후 강의의 명령과 출력을 거의 그대로 쓸 수 있다.

---

## 2. 무엇을 만드나

```txt
내 노트북(WSL) ──SSH 22 · NodePort 30000-32767──▶ iot-step3-igw (인터넷 게이트웨이)
                                                     │
┌─ iot-step3-vpc  192.168.0.0/16 ────────────────────┼───────────────┐
│ ┌─ iot-step3-subnet-public-a  192.168.56.0/24 (ap-northeast-2a) ─┐ │
│ │   cp 192.168.56.10    worker1 192.168.56.11    worker2 .12      │ │
│ │   (서로는 사설 IP로, 모든 프로토콜 허용)                          │ │
│ └─────────────────────────────────────────────────────────────────┘ │
└────────────────────────────────────────────────────────────────────┘
```

| 자원 | 이름 | 하는 일 |
| --- | --- | --- |
| VPC | `iot-step3-vpc` | 이 실습 전용 네트워크 `192.168.0.0/16` |
| 인터넷 게이트웨이 | `iot-step3-igw` | VPC와 인터넷을 잇는 문 |
| 서브넷 | `iot-step3-subnet-public-a` | 노드 3대가 놓이는 `192.168.56.0/24`. 만들어지는 서버에 공인 IP를 자동으로 줌 |
| 라우팅 테이블 | `iot-step3-rtb-public` | "인터넷(0.0.0.0/0)으로 가는 길은 인터넷 게이트웨이" |
| 보안 그룹 | `iot-step3-sg-node` | 방화벽. ① 노드끼리 **모든 프로토콜** 허용 ② **내 공인 IP**에서만 SSH(22) · NodePort(30000-32767) |
| 키 페어 | `key-iot-step3` | SSH 접속용 열쇠. 개인 키는 `~/.iot-step3/key-iot-step3.pem` |
| EC2 3대 | `iot-step3-instance-{cp,worker1,worker2}` | Rocky Linux 9, t3.medium(2 vCPU · 4GB), 디스크 30GB gp3 |

### 2.1 강의 스크립트에서 바꾼 것

스크립트는 강의(01-04 부록)의 `create · stop · start · delete-cluster.sh`를 가져와 아래만 바꿨다. 스크립트 안에도 `[바꿈]` · `[추가]`로 표시했다.

| 바꾼 것 | 강의 | step3.0 | 이유 |
| --- | --- | --- | --- |
| 이름 · 태그 | `k8s-core-cluster-*`, `Organization=k8s-core`, `Project=cluster` | `iot-step3-*`, `Organization=iot`, `Project=step3` | step3 계획의 이름 규칙 |
| 개인 키 위치 | `~/.ssh/key-k8s-core.pem` | `~/.iot-step3/key-iot-step3.pem` | 비밀값은 `~/.iot-step3/`에만 (step3 결정) |
| 메타데이터(IMDS) | 기본값 | **IMDSv2만 · 홉 제한 1** | Pod가 노드의 메타데이터 주소에 닿지 못하게 (7.4에서 확인) |
| 디스크 | 인스턴스를 지울 때 따라 지워지는지 AMI 설정에 맡김 | `DeleteOnTermination=true` 명시 | 삭제 후 디스크 요금이 남지 않게 |
| 공인 IP 확인 | 못 받아 와도 진행 | 못 받아 오면 멈춤 | 빈 값이면 보안 그룹에 `/32`가 들어가 오류 |
| 접속 | 공인 IP를 표에서 보고 직접 입력 | `~/.iot-step3/ssh_config`를 만들어 `ssh cp`로 접속 | 기동할 때마다 IP가 바뀌어도 이름은 그대로 |
| 정지 | 바로 정지 | WSL simulator가 돌면 멈춤 | 꺼진 동안 SQS에 메시지가 쌓이지 않게 (step3 결정) |
| 삭제 | 바로 삭제 | `delete` 입력 확인 + 남은 자원 수 출력 | 실수 방지, 고아 자원 0 확인 |
| 설정 | 스크립트마다 반복 | `env.sh` 한 곳 | 이름을 바꿀 때 한 곳만 고침 |

인스턴스에 **IAM 역할(인스턴스 프로필)을 붙이지 않는 것**은 강의와 같다. Pod의 AWS 권한은 3.5에서 만드는 워크로드별 IAM 사용자 키로만 준다.

---

## 3. 스크립트 읽기

| 파일 | 하는 일 |
| --- | --- |
| `infra/step3/ec2/env.sh` | 4개가 함께 읽는 설정 (이름 · 리전 · 노드 목록 · 공통 함수). 직접 실행하지 않음 |
| `create-cluster.sh` | 네트워크 → 보안 그룹 → 키 페어 → EC2 3대를 만들고, 노드 표와 SSH 설정을 출력 |
| `stop-cluster.sh` | worker 2대 → cp 순서로 정지 |
| `start-cluster.sh` | 보안 그룹의 허용 IP를 지금 내 IP로 바꾸고 → cp → worker 순서로 기동, 노드 표 · SSH 설정 갱신 |
| `delete-cluster.sh` | 만든 순서의 반대로 모두 삭제 (step3.14에서) |

`create-cluster.sh`의 핵심 줄:

```bash
# 보안 그룹: 노드끼리는 모든 프로토콜(-1). Calico IPIP는 TCP · UDP가 아니라 IP 프로토콜 4라서 "모든 TCP"로는 안 된다
aws ec2 authorize-security-group-ingress --group-id "$SG_ID" \
  --ip-permissions "IpProtocol=-1,UserIdGroupPairs=[{GroupId=$SG_ID}]"
# 내 공인 IP에서만 SSH · NodePort
aws ec2 authorize-security-group-ingress --group-id "$SG_ID" \
  --ip-permissions "IpProtocol=tcp,FromPort=22,ToPort=22,IpRanges=[{CidrIp=$MY_IP}]" \
                   "IpProtocol=tcp,FromPort=30000,ToPort=32767,IpRanges=[{CidrIp=$MY_IP}]"

# 노드 하나 만들기 (cp · worker1 · worker2 반복)
aws ec2 run-instances --image-id "$AMI_ID" --instance-type t3.medium \
  --key-name key-iot-step3 --subnet-id "$SUBNET_ID" --private-ip-address 192.168.56.10 \
  --security-group-ids "$SG_ID" \
  --block-device-mappings "DeviceName=/dev/sda1,Ebs={VolumeSize=30,VolumeType=gp3,DeleteOnTermination=true}" \
  --metadata-options "HttpEndpoint=enabled,HttpTokens=required,HttpPutResponseHopLimit=1" \
  --user-data "#cloud-config ... hostname: cp"
```

| 옵션 | 뜻 |
| --- | --- |
| `--private-ip-address` | 사설 IP를 고정한다 (기동 · 정지해도 그대로) |
| `--block-device-mappings` | 디스크 30GB, gp3, 인스턴스를 지우면 함께 지움 |
| `HttpTokens=required` | 메타데이터를 읽으려면 먼저 토큰을 받아야 한다 (IMDSv2만) |
| `HttpPutResponseHopLimit=1` | 토큰 응답이 **한 홉만** 간다 → 노드 자신은 받지만, 컨테이너 네트워크를 한 번 더 거치는 Pod는 못 받는다 |
| `--user-data` | 처음 부팅할 때 cloud-init이 호스트 이름을 `cp`로 정한다 |

AMI는 Rocky Linux 공식 계정(`792107900819`)의 `Rocky-9-EC2-Base-9.*` 중 가장 최근 것을 고른다.

---

## 4. 코드 받기

**T1**:

```bash
cd ~/iot-cloud/iot-app
git pull
ls infra/step3/ec2/
```

**이렇게 보이면 성공**:

```txt
create-cluster.sh  delete-cluster.sh  env.sh  start-cluster.sh  stop-cluster.sh
```

---

## 5. 노드 3대 만들기

```bash
bash infra/step3/ec2/create-cluster.sh
```

2 ~ 3분 걸린다 (마지막 `wait instance-running`이 가장 오래 걸림).

**이렇게 보이면 성공**:

```txt
AMI: ami-xxxxxxxxxxxxxxxxx
VPC: vpc-xxxxxxxxxxxxxxxxx
IGW: igw-xxxxxxxxxxxxxxxxx
Subnet: subnet-xxxxxxxxxxxxxxxxx
Route table: rtb-xxxxxxxxxxxxxxxxx
Security group: sg-xxxxxxxxxxxxxxxxx (SSH · NodePort 허용: {내 공인 IP}/32)
Key pair: key-iot-step3 → /home/{WSL 사용자}/.iot-step3/key-iot-step3.pem
Instance: cp (192.168.56.10)
Instance: worker1 (192.168.56.11)
Instance: worker2 (192.168.56.12)
NAME      PRIVATE_IP      PUBLIC_IP
cp        192.168.56.10   {cp 공인 IP}
worker1   192.168.56.11   {worker1 공인 IP}
worker2   192.168.56.12   {worker2 공인 IP}
SSH 설정: /home/{WSL 사용자}/.iot-step3/ssh_config  →  ssh -F /home/{WSL 사용자}/.iot-step3/ssh_config cp
```

- 자원이 만들어진 순서대로 ID가 나온다.
- 마지막 표에 **사설 IP 3개가 `.10 · .11 · .12`**, 공인 IP 3개가 모두 채워져 있으면 성공이다.
- 실패하면 중간에 멈추고 AWS 오류가 나온다 → [11. 문제 해결](#11-문제-해결). 만들다 만 자원이 있으면 다시 만들기 전에 `delete-cluster.sh`로 지운다 (P1).

만든 결과 확인 (콘솔 대신 CLI로):

```bash
aws ec2 describe-instances --filters Name=tag:Project,Values=step3 Name=instance-state-name,Values=running \
  --query 'Reservations[].Instances[].[Tags[?Key==`Name`]|[0].Value,InstanceType,MetadataOptions.HttpTokens,MetadataOptions.HttpPutResponseHopLimit,IamInstanceProfile.Arn]' \
  --output table
```

**이렇게 보이면 성공**: 3줄 모두 `t3.medium`, **`required`**, **`1`**, 마지막 칸 **`None`**(IAM 역할 없음).

```txt
-------------------------------------------------------------------------
|                           DescribeInstances                           |
+------------------------------+------------+-----------+----+----------+
|  iot-step3-instance-cp       |  t3.medium |  required |  1 |  None    |
|  iot-step3-instance-worker1  |  t3.medium |  required |  1 |  None    |
|  iot-step3-instance-worker2  |  t3.medium |  required |  1 |  None    |
+------------------------------+------------+-----------+----+----------+
```

---

## 6. 이름으로 접속하게 하기

`create-cluster.sh`가 만든 `~/.iot-step3/ssh_config`에는 노드 3대의 공인 IP · 사용자(`rocky`) · 개인 키가 들어 있다. 내 SSH 설정(`~/.ssh/config`)이 이 파일을 읽게 **한 번만** 연결해 두면, 앞으로는 `ssh cp`만 치면 된다.

```bash
mkdir -p ~/.ssh && chmod 700 ~/.ssh && touch ~/.ssh/config && chmod 600 ~/.ssh/config
grep -q 'iot-step3/ssh_config' ~/.ssh/config || { echo 'Include ~/.iot-step3/ssh_config'; cat ~/.ssh/config; } > /tmp/sshcfg && mv /tmp/sshcfg ~/.ssh/config
head -1 ~/.ssh/config
```

**이렇게 보이면 성공**: `Include ~/.iot-step3/ssh_config`

> `Include`는 `~/.ssh/config`의 **맨 위**에 있어야 한다 (다른 `Host` 블록 안에 들어가면 그 Host에만 적용된다). 위 명령은 맨 위에 넣는다.<br />
> 기동할 때마다 공인 IP가 바뀌어도 `start-cluster.sh`가 `ssh_config`를 다시 쓰므로 `ssh cp`는 그대로다. 호스트 키도 IP가 아니라 `iot-step3-cp` 같은 이름으로 기억하므로(`HostKeyAlias`), 기동할 때마다 `yes`를 다시 묻지 않는다.

첫 접속:

```bash
ssh cp
```

처음에는 호스트 키 확인 질문이 나온다. `yes` 입력.

```txt
The authenticity of host 'iot-step3-cp' can't be established.
ED25519 key fingerprint is SHA256:...
Are you sure you want to continue connecting (yes/no/[fingerprint])? yes
[rocky@cp ~]$
```

**이렇게 보이면 성공**: 프롬프트가 **`[rocky@cp ~]$`**. `exit`로 나온다.

worker 2대도 한 번씩 접속해 `yes`를 해 둔다:

```bash
ssh worker1 hostname
ssh worker2 hostname
```

각각 `yes` 후 **`worker1`**, **`worker2`**가 나오면 된다.

> 부팅 직후 1분쯤은 `Connection refused`가 나올 수 있다 (SSH가 아직 안 뜸). 30초 뒤 다시.

---

## 7. 노드 확인

### 7.1 인터페이스와 경로 (cp에서)

```bash
ssh cp 'ip -br -4 addr; ip route'
```

**이렇게 보이면 성공**:

```txt
lo               UNKNOWN        127.0.0.1/8
eth0             UP             192.168.56.10/24
default via 192.168.56.1 dev eth0 proto dhcp src 192.168.56.10 metric 100
192.168.56.0/24 dev eth0 proto kernel scope link src 192.168.56.10 metric 100
```

인터페이스는 **`eth0` 하나**이고, 사설 IP와 기본 경로가 모두 여기에 있다. 노드 주소가 하나로 정해지므로 3.1의 `--node-ip`도 이 값(`192.168.56.10`)이다.

### 7.2 노드끼리 통신 (사설 IP)

```bash
ssh cp 'ping -c 2 192.168.56.11; ping -c 2 192.168.56.12'
```

**이렇게 보이면 성공**: 두 번 모두 **`2 packets transmitted, 2 received, 0% packet loss`**.

### 7.3 노드마다 다른 값

kubeadm은 노드마다 호스트 이름 · MAC 주소 · `product_uuid`가 달라야 한다.

```bash
for n in cp worker1 worker2; do
  ssh $n 'echo "$(hostname)  $(cat /sys/class/net/eth0/address)  $(sudo cat /sys/class/dmi/id/product_uuid)"'
done
```

**이렇게 보이면 성공**: 3줄의 이름 · MAC · uuid가 **모두 다르다**.

```txt
cp       0a:xx:xx:xx:xx:xx  ec2xxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
worker1  0a:xx:xx:xx:xx:xx  ec2xxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
worker2  0a:xx:xx:xx:xx:xx  ec2xxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
```

다른 노드의 **이름**은 아직 해석되지 않는다 (`ssh cp 'getent hosts worker1'` → 출력 없음). 노드끼리 이름 등록(`/etc/hosts`)은 3.1에서 한다.

### 7.4 메타데이터(IMDS) 막힘과 IAM 역할 없음

```bash
ssh cp '
curl -s -o /dev/null -w "토큰 없이(IMDSv1): %{http_code}\n" http://169.254.169.254/latest/meta-data/
T=$(curl -s -X PUT http://169.254.169.254/latest/api/token -H "X-aws-ec2-metadata-token-ttl-seconds: 60")
curl -s -o /dev/null -w "IAM 역할: %{http_code}\n" -H "X-aws-ec2-metadata-token: $T" http://169.254.169.254/latest/meta-data/iam/
'
```

**이렇게 보이면 성공**:

```txt
토큰 없이(IMDSv1): 401
IAM 역할: 404
```

| 결과 | 뜻 |
| --- | --- |
| **401** | 토큰 없는 옛 방식(IMDSv1)은 거절된다 |
| **404** | 토큰이 있어도 `iam/`이 없다 = 이 노드에 IAM 역할이 없다 → 노드에서 훔쳐 갈 AWS 자격 증명이 없다 |

> 홉 제한 1이 **Pod에서** 토큰을 못 받게 하는지는 Pod가 생긴 뒤 3.11에서 확인한다. 노드 자신(지금)은 한 홉이라 토큰을 받는다.

### 7.5 swap · firewalld

강의(01-04)대로 Rocky 공식 AMI에는 swap과 firewalld가 없다. 3.1에서 이 둘을 끄는 단계는 건너뛴다.

```bash
ssh cp 'swapon --show | wc -l; systemctl is-active firewalld'
```

**이렇게 보이면 성공**: `0` 과 `inactive` (또는 `could not be found` 류 메시지).

---

## 8. 정지 · 기동

쉬는 동안에는 반드시 정지한다. 정지한 동안 인스턴스 요금은 없고 디스크 요금만 나간다.

### 8.1 정지

**3.5 이후 simulator를 WSL에서 돌리고 있다면 먼저 `quit`으로 끈다.** 켜져 있으면 스크립트가 멈추고 알려 준다.

```bash
bash infra/step3/ec2/stop-cluster.sh
```

**이렇게 보이면 성공** (1 ~ 2분):

```txt
stopped: worker1 · worker2
stopped: cp
```

worker를 먼저 끄고 cp를 나중에 끈다. Control Plane이 마지막까지 살아 있어야 worker가 "사라졌다"는 상태가 깔끔하게 남는다.

### 8.2 기동

```bash
bash infra/step3/ec2/start-cluster.sh
```

**이렇게 보이면 성공** (1 ~ 2분):

```txt
Security group: sg-xxxxxxxxxxxxxxxxx (SSH · NodePort 허용: {지금 내 공인 IP}/32)
running: cp
running: worker1 · worker2
NAME      PRIVATE_IP      PUBLIC_IP
cp        192.168.56.10   {새 공인 IP}
worker1   192.168.56.11   {새 공인 IP}
worker2   192.168.56.12   {새 공인 IP}
SSH 설정: ...
WSL simulator는 클러스터가 다시 Ready가 된 뒤에 켠다 (3.2 이후).
```

- **사설 IP는 그대로, 공인 IP는 바뀐다.** `ssh cp`는 그대로 된다 (`ssh_config`가 새로 써짐).
- cp를 먼저 켠다. worker가 켜질 때 바로 Control Plane에 연결되게 하기 위해서다.
- 장소(집 ↔ 학원)가 바뀌면 내 공인 IP도 바뀐다. 이 스크립트가 보안 그룹의 허용 IP를 지금 IP로 바꿔 준다.

> 클러스터가 이미 켜져 있는데 **접속 장소만 바뀐 경우**에도 이 스크립트를 실행하면 된다. 켜진 노드는 그대로 두고 보안 그룹 · `ssh_config`만 갱신한다.

---

## 9. 비용

| 무엇 | 언제 요금이 나가나 |
| --- | --- |
| EC2 t3.medium × 3 | **켜져 있는 동안** (정지하면 없음) |
| EBS gp3 30GB × 3 | **지울 때까지 계속** (정지해도 나감) |
| 공인 IPv4 3개 | 켜져 있는 동안 |
| VPC · 서브넷 · 인터넷 게이트웨이 · 보안 그룹 · 키 페어 | 없음 |

- 요금은 리전 · 시점마다 다르므로 AWS 요금 페이지에서 확인한다.
- t3는 CPU 크레딧이 기본 **unlimited**다. 오래 CPU를 많이 쓰면 추가 요금이 붙을 수 있으므로, 3.9 · 3.10의 부하 시험은 짧게 하고 끝나면 정지한다.
- 11/19에 만드는 AWS Budgets(일 $15)가 정지를 잊은 날을 알려 준다 (몇 시간 늦게 옴).

---

## 10. 삭제 (step3를 모두 마친 뒤)

**지금은 실행하지 않는다.** step3.14(정리)에서, 또는 만들다 실패해서 처음부터 다시 할 때만 쓴다. 되돌릴 수 없다.

```bash
bash infra/step3/ec2/delete-cluster.sh
```

`delete`를 입력해야 진행된다. **이렇게 보이면 성공** (3 ~ 5분):

```txt
iot-step3 의 EC2 3대 · 디스크 · 네트워크 · 키 페어를 모두 지운다. 계속하려면 delete 입력: delete
terminated: i-xxxxxxxxxxxxxxxxx  i-xxxxxxxxxxxxxxxxx  i-xxxxxxxxxxxxxxxxx
deleted: sg-xxxxxxxxxxxxxxxxx
deleted: rtb-xxxxxxxxxxxxxxxxx
deleted: subnet-xxxxxxxxxxxxxxxxx
deleted: igw-xxxxxxxxxxxxxxxxx
deleted: vpc-xxxxxxxxxxxxxxxxx
deleted: key pair key-iot-step3
deleted: /home/{WSL 사용자}/.iot-step3/key-iot-step3.pem
deleted: /home/{WSL 사용자}/.iot-step3/ssh_config
== 남은 iot-step3 자원 (모두 0이면 끝)
instances          0
volumes            0
security-groups    0
subnets            0
route-tables       0
internet-gateways  0
vpcs               0
```

마지막 7줄이 **모두 0**이면 고아 자원이 없다. 다시 만들 때 호스트 키 경고가 나오면 P6.

---

## 11. 문제 해결

#### P1. `이미 iot-step3 자원이 있다. delete-cluster.sh 로 정리한 뒤 다시 실행한다.`

같은 태그의 VPC가 이미 있다 (이전에 만들었거나, 만들다 중간에 실패함). 이미 잘 만들어졌다면 다시 만들 필요가 없다 → `start-cluster.sh`. 중간에 실패한 것이면 `delete-cluster.sh`로 지우고 다시 `create-cluster.sh`.

#### P2. `An error occurred (UnauthorizedOperation)` / `AccessDenied`

이 IAM 사용자에게 그 작업 권한이 없거나, 운영자 규칙상 아직 쓸 수 없는 서비스다 (0.2). 오류 줄의 작업 이름(예: `ec2:CreateVpc`)을 운영자에게 확인한다. 만들다 만 자원은 `delete-cluster.sh`로 지운다.

#### P3. `ssh: connect to host ... port 22: Connection timed out`

| 원인 | 확인 · 해결 |
| --- | --- |
| 내 공인 IP가 바뀜 (장소 이동, 공유기 재시작) | `bash infra/step3/ec2/start-cluster.sh` (켜진 노드는 그대로, 보안 그룹 · `ssh_config`만 갱신) |
| 노드가 정지 상태 | 같은 명령 (정지된 노드를 켬) |
| 회사 · 학원 네트워크가 22번 밖으로 나가는 것을 막음 | 다른 네트워크(휴대폰 핫스팟 등)에서 시도 |

#### P4. `WARNING: UNPROTECTED PRIVATE KEY FILE!` / `bad permissions`

개인 키 권한이 넓다. 키가 Windows 폴더(`/mnt/c/...`)에 있으면 생긴다 (이 스크립트는 WSL 홈 `~/.iot-step3/`에 만들므로 보통은 안 생김).

```bash
chmod 700 ~/.iot-step3 && chmod 400 ~/.iot-step3/key-iot-step3.pem
```

#### P5. `InsufficientInstanceCapacity` / `Unsupported` (가용 영역)

`ap-northeast-2a`에 t3.medium 여유가 없다. 지운 뒤 다른 가용 영역으로:

```bash
bash infra/step3/ec2/delete-cluster.sh
sed -i 's/^AZ=.*/AZ="${AWS_REGION}c"/' infra/step3/ec2/env.sh
bash infra/step3/ec2/create-cluster.sh
```

(바꾼 `env.sh`는 커밋하지 않고 `git checkout -- infra/step3/ec2/env.sh`로 되돌려도 된다. 정지 · 기동 · 삭제는 태그로 찾으므로 영향 없음.)

#### P6. `WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!` / `Host key verification failed`

삭제 후 다시 만들어서 같은 이름(`iot-step3-cp`)의 노드 호스트 키가 바뀌었다. 예전 기억을 지운다:

```bash
for n in cp worker1 worker2; do ssh-keygen -R iot-step3-$n; done
```

#### P7. 삭제 중 `DependencyViolation`

인스턴스가 완전히 사라지기 전에 보안 그룹 · 서브넷을 지우려 했다. 1분 뒤 `delete-cluster.sh`를 다시 실행한다 (이미 지운 것은 건너뜀).

#### P8. `내 공인 IP를 알아내지 못했다`

`https://checkip.amazonaws.com`에 닿지 않는다. 인터넷 연결을 확인하고 `curl -s https://checkip.amazonaws.com`이 IP를 돌려주는지 본다.

#### P9. `ssh cp` → `Could not resolve hostname cp`

6장의 `Include` 줄이 없거나 `~/.iot-step3/ssh_config`가 없다. `head -1 ~/.ssh/config`와 `cat ~/.iot-step3/ssh_config`를 확인하고, 없으면 `start-cluster.sh`(파일 다시 만듦) → 6장.

---

## 12. 결과 요약

### 완료 기준

| 확인 | 기준 | 어디서 |
| --- | --- | --- |
| 노드 3대 | `running`, 사설 IP `.10 · .11 · .12` | 5장 표 |
| 접속 | `ssh cp` · `ssh worker1` · `ssh worker2` 모두 됨, 호스트 이름 일치 | 6장 |
| 사설 IP 통신 | cp → worker1 · worker2 ping 손실 0% | 7.2 |
| 노드 고유값 | 이름 · MAC · `product_uuid` 모두 다름 | 7.3 |
| 보안 설정 | IMDSv1 `401`, IAM 역할 `404`, 홉 제한 `1`, 인스턴스 프로필 `None` | 5장 표 · 7.4 |
| 정지 · 기동 | worker → cp 정지, cp → worker 기동 후 `ssh cp` 그대로 됨 | 8장 |

### 실제 실행 결과 (실행 후 채움)

| 항목 | 결과 |
| --- | --- |
| 실행 날짜 · AWS CLI 버전 | |
| AMI ID | |
| 만들기 걸린 시간 | |
| 공인 IP (만든 직후 → 정지 · 기동 후) | |
| 7.4 IMDS 결과 | |

다음 단계: **3.1 노드 준비** (패키지 갱신, hosts, containerd, kubeadm · kubelet · kubectl v1.36 설치).
