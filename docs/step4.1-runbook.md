# step4.1 EKS 만들기

운영 환경 **EKS Auto Mode 클러스터** `iot-eks`를 만든다. VPC는 EKS가 제공하는 CloudFormation 템플릿(가용 영역 2개)으로, 클러스터는 AWS CLI 스크립트로 만든다. 만든 뒤 WSL에서 `kubectl`로 접속하고, Pod를 배포하면 **노드가 저절로 생기고 ECR에서 바로 이미지를 받는 것**을 확인한다. 마지막으로 step3에서 직접 한 일 중 **EKS가 대신하는 일**을 정리한다.

| 이번에 하는 것 | 결과 |
| --- | --- |
| WSL에 `kubectl` · `helm` 설치 | `kubectl` 1.36 · `helm` v4.3.1 (cp와 같은 버전) |
| 점검 (`check-before.sh`) | aws CLI 버전 · VPC / 탄력적 IP 한도 · 이름 충돌 확인 |
| `create-eks.sh` | IAM 역할 2개 · VPC 스택 `iot-step4-vpc` · 클러스터 `iot-eks` **ACTIVE** · context `iot-eks` |
| `node-test.sh` | Pod 2개 → **Auto Mode가 노드를 만든다**, ECR 이미지를 **설정 없이** 받는다 |
| EKS가 대신하는 일 | step3(직접 구축) ↔ EKS 비교표 |

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. 명령은 **모두 WSL**에서 실행한다.
- 상자마다 **"이렇게 보이면 성공"** 출력이 있다. 다르면 9. 문제 해결에서 같은 증상을 찾는다.
- **이번 단계부터 EKS는 켜 둔다** (4.x 동안). EKS는 정지 기능이 없어 시간당 요금이 계속 나간다 → 8장에서 상태와 요금을 확인한다. **EC2 개발 클러스터는 정지 상태로 둔다** (앱은 한 클러스터에서만 돌린다).

> **이 문서의 출력은 11/24 실제 실행 결과다** (화면 그림과 같다). 결과는 10장 끝 표에 모았다.<br />
> 계정 ID(`111122223333`) · 리소스 ID · 노드 이름 · 인스턴스 유형 · 시각은 내 화면과 다르다. **굵은 글자**가 같으면 성공이다.<br />
> 화면 그림을 노션에 올릴 때 **계정 ID는 가린다.**

---

## 목차

0. 시작 전에
1. 만드는 것
2. 도구 설치 (`install-tools.sh`)
3. 점검 (`check-before.sh`)
4. EKS 만들기 (`create-eks.sh`)
5. 콘솔에서 보기
6. 노드가 저절로 생기는지 (`node-test.sh`)
7. EKS가 대신하는 일 (step3 ↔ EKS)
8. 켜 두는 동안: 상태와 요금 (`status.sh`)
9. 문제 해결
10. 결과 요약

---

## 0. 시작 전에

```bash
cd ~/iot-cloud/iot-app
git pull
git -C ../iot-manifests pull
ls infra/step4/eks
```

| 항목 | 확인 (WSL) | 이렇게 나오면 됨 |
| --- | --- | --- |
| 최신 코드 | `ls infra/step4/eks` | `check-before.sh  cluster-trust.json  create-eks.sh  env.sh  install-tools.sh  node-test.sh  node-trust.json  status.sh` |
| AWS 로그인 | `aws sts get-caller-identity --query Account --output text` | 계정 ID |
| EC2 개발 클러스터 | `aws ec2 describe-instances --filters Name=tag:Project,Values=step3 --query 'Reservations[].Instances[].State.Name' --output text` | **`stopped stopped stopped`** (켜져 있으면 `bash infra/step3/stop-step.sh`) |

> EC2 클러스터와 EKS는 같은 SQS · DynamoDB · SNS를 쓴다. 두 곳에서 앱이 같이 돌면 큐 메시지를 나눠 가져가므로 **앱은 한 클러스터에서만** 돌린다. 4.1은 EKS에 앱을 올리지 않지만, 처음부터 정지 상태로 맞춰 둔다.

---

## 1. 만드는 것

```txt
 리전 ap-northeast-2
 ├── step3 VPC 192.168.0.0/16 ── EC2 kubeadm 3대 (개발/테스트, 정지)
 └── iot-step4-vpc 10.0.0.0/16  (CloudFormation · EKS 제공 템플릿)
     ├── ap-northeast-2a  공용 10.0.0.0/18  ─ NAT ①      사설 10.0.128.0/18 ─┐
     └── ap-northeast-2b  공용 10.0.64.0/18 ─ NAT ②      사설 10.0.192.0/18 ─┤
                                                                              ▼
                              EKS iot-eks (Auto Mode, 1.36) ── 노드는 사설 서브넷에, Pod 요청에 맞춰 생겼다 사라짐
                              Control Plane (apiserver · etcd) ── AWS가 운영, 우리는 API 주소만 쓴다
       WSL ── kubectl / helm (IAM 인증, context iot-eks) ──▶ API 주소
```

| 자원 | 이름 | 만드는 곳 | 요금 |
| --- | --- | --- | --- |
| IAM 역할 (클러스터) | `iot-step4-eks-cluster-role` | `create-eks.sh` 1/4 | 없음 |
| IAM 역할 (노드) | `iot-step4-eks-node-role` | `create-eks.sh` 1/4 | 없음 |
| VPC · 서브넷 4개 · NAT 2개 · 탄력적 IP 2개 | 스택 `iot-step4-vpc` | `create-eks.sh` 2/4 | **NAT 시간당 + 처리 데이터, 공인 IPv4 시간당** |
| EKS 클러스터 | `iot-eks` | `create-eks.sh` 3/4 | **시간당** |
| 노드 (EC2) | Auto Mode가 이름을 붙임 | Pod가 생길 때 Auto Mode | **시간당 + Auto Mode 관리 요금** |

| 정한 값 | 이유 |
| --- | --- |
| VPC `10.0.0.0/16` | 템플릿 기본값 `192.168.0.0/16`이 step3 VPC와 같다. 나중에 연결할 수 있게, 화면에서 헷갈리지 않게 나눈다 |
| 가용 영역 2개 · NAT 2개 | 템플릿 그대로 (4.0 결정). 가용 영역 하나가 멈춰도 다른 쪽 노드가 인터넷(IoT · SQS 등)에 나간다 |
| 클러스터는 **사설 서브넷**에만 | 노드에 공인 IP가 없다. 인터넷 입구는 공용 서브넷의 ALB만 (4.3) |
| Kubernetes **1.36** | step3 kubeadm 클러스터와 같은 버전 → 같은 chart · 같은 동작 |
| 지원 방식 **STANDARD** | 표준 지원 기간이 끝난 버전에 붙는 연장 지원 요금을 받지 않는다 |
| IAM 역할 이름 `iot-step4-eks-*` | 강의의 `AmazonEKSAuto*` 역할과 **같은 정책**, 이름만 우리 규칙(`iot-` 접두사). 4.9에서 우리 것만 골라 지운다 |
| 태그 `Organization=iot` · `Project=step4` | step3 자원(`Project=step3`)과 구분 |

---

## 2. 도구 설치 (`install-tools.sh`)

step3에서는 cp에 접속(`ssh cp`)해서 `kubectl` · `helm`을 썼다. EKS는 **WSL에서 바로** 쓴다.

```bash
bash infra/step4/eks/install-tools.sh
source ~/.bashrc
```

**이렇게 보이면 성공** — **`설치`**(또는 `있음`) 2개, 마지막에 `kubectl` **v1.36.x** · `helm` **v4.3.1**. 실제(11/24):

```txt
== 1/3 kubectl 1.36
설치      kubectl v1.36.6 (sha256 확인)

== 2/3 helm v4.3.1
설치      helm v4.3.1 (sha256 확인)

== 3/3 PATH
추가      ~/.bashrc 에 ~/.local/bin (새 터미널부터 적용)

Client Version: v1.36.6
v4.3.1+gc0d08d0
지금 터미널에도 쓰려면: source ~/.bashrc
```

| 보이는 것 | 뜻 |
| --- | --- |
| `sha256 확인` | 받은 파일이 공식 배포 파일과 같은지 확인하고 설치했다 (다르면 멈춘다) |
| `~/.local/bin` | `sudo` 없이 내 계정에만 설치한다 |

---

## 3. 점검 (`check-before.sh`)

아무것도 만들지 않고 확인만 한다.

```bash
bash infra/step4/eks/check-before.sh
```

**이렇게 보이면 성공** — 도구 3개 **됨**, 한도 2개 **됨**, 이름 4개 **없음**, 마지막 **`점검 통과`**. 실제(11/24):

```txt
== 1/3 도구
됨     aws CLI 2.40.0                 2.22.0 이상 (EKS Auto Mode 옵션 있음)
됨     kubectl                        Client Version: v1.36.6
됨     helm                           v4.3.1+gc0d08d0

== 2/3 계정 한도 (리전 ap-northeast-2)
계정 111122223333
됨     VPC 1 / 한도 5                 +1 (iot-step4-vpc) 가능
됨     탄력적 IP 0 / 한도 5           +2 (NAT 2개) 가능

== 3/3 이름 충돌 (있으면 create-eks.sh가 그대로 이어서 쓴다)
-      스택 iot-step4-vpc             없음
-      클러스터 iot-eks               없음
-      역할 iot-step4-eks-cluster-role 없음
-      역할 iot-step4-eks-node-role   없음

점검 통과 → bash infra/step4/eks/create-eks.sh
```

| 보이는 것 | 뜻 |
| --- | --- |
| VPC `1` | 지금 있는 VPC (step3 VPC). 기본 VPC가 있는 계정이면 2로 나온다. EKS VPC가 하나 더 생긴다 |
| 탄력적 IP | NAT 게이트웨이 2개가 하나씩 쓴다 (step3 EC2는 탄력적 IP가 아니라 자동 공인 IP) |
| 이름 `없음` | 처음 만든다. 중간에 끊겨 다시 실행하면 `있음` · `CREATE_COMPLETE` · `ACTIVE`가 나오고 `create-eks.sh`가 이어서 한다 |

---

## 4. EKS 만들기 (`create-eks.sh`)

**15 ~ 20분** 걸린다. 터미널을 닫지 않는다 (닫혀도 다시 실행하면 이어서 한다).

```bash
bash infra/step4/eks/create-eks.sh
```

**이렇게 보이면 성공** — 역할 2개 **만듦**, VPC **`CREATE_COMPLETE`** · 공용 2 · 사설 2, 클러스터 표 **`ACTIVE` · `1.36` · autoMode `True` · alb `True` · ebs `True` · `STANDARD`**, 마지막에 `kubectl`이 응답. 실제(11/24):

```txt
계정 111122223333 · 리전 ap-northeast-2 · 클러스터 iot-eks (1.36)

== 1/4 IAM 역할
만듦      iot-step4-eks-cluster-role
          + AmazonEKSClusterPolicy
          + AmazonEKSComputePolicy
          + AmazonEKSBlockStoragePolicyV2
          + AmazonEKSLoadBalancingPolicy
          + AmazonEKSNetworkingPolicy
만듦      iot-step4-eks-node-role
          + AmazonEKSWorkerNodeMinimalPolicy
          + AmazonEC2ContainerRegistryPullOnly

== 2/4 VPC 스택 iot-step4-vpc (3 ~ 5분)
만드는 중 ... (NAT 게이트웨이 2개가 가장 오래 걸린다)
CREATE_COMPLETE (2m59s)  VPC vpc-04db11a86aedfc887
  10.0.0.0/18     ap-northeast-2a   공용(elb)          subnet-06c6f458bf2f4178d
  10.0.128.0/18   ap-northeast-2a   사설(internal-elb) subnet-006794fbd2c227204
  10.0.192.0/18   ap-northeast-2b   사설(internal-elb) subnet-04cb2887e7d5f7936
  10.0.64.0/18    ap-northeast-2b   공용(elb)          subnet-017d1d1fcd2c46cfa

== 3/4 클러스터 iot-eks (10 ~ 15분)
만드는 중 ...
  3m10s  CREATING
  4m08s  CREATING
  ...
  15m03s  CREATING
----------------------------------------------------------------------------------
|                                 DescribeCluster                                |
+------+-----------+-------+-------------------------+---------+-----------+------+
| alb  | autoMode  |  ebs  |        nodePools        | status  |  support  |version|
+------+-----------+-------+-------------------------+---------+-----------+------+
| True |  True     |  True |  general-purpose,system |  ACTIVE |  STANDARD | 1.36 |
+------+-----------+-------+-------------------------+---------+-----------+------+
ACTIVE (16m04s)

== 4/4 WSL kubeconfig (context iot-eks) → 접속 확인
context   iot-eks (arn:aws:eks:ap-northeast-2:111122223333:cluster/iot-eks)
No resources found
No resources found
NAME              NODECLASS   NODES   READY   AGE
general-purpose   default     0       True    2m3s
system            default     0       True    2m3s

끝 (16m10s). 노드가 없거나 1대여도 정상이다 → 6장 node-test.sh 에서 노드가 생기는 것을 본다
```

| 단계 | 하는 일 | 보이는 것의 뜻 |
| --- | --- | --- |
| 1/4 클러스터 역할 | EKS가 이 역할로 **노드(EC2) · EBS · 로드밸런서 · 네트워크 인터페이스**를 만든다 | 정책 5개 = Auto Mode가 대신 하는 일의 권한 (Compute = 노드, BlockStorage = EBS, LoadBalancing = ALB, Networking = ENI) |
| 1/4 노드 역할 | Auto Mode가 만든 노드가 이 역할로 동작한다 | `AmazonEC2ContainerRegistryPullOnly` = **ECR pull 권한** (4.0.3에서 직접 만든 노드 역할과 같은 일) |
| 2/4 VPC | 공용 서브넷 태그 `kubernetes.io/role/elb`, 사설 `internal-elb` | ALB가 들어갈 서브넷을 Auto Mode가 이 태그로 찾는다 (4.3) |
| 3/4 클러스터 | 사설 서브넷 2개에, Auto Mode 3가지(노드 · ALB · EBS)를 켜고 만든다 | `autoMode` · `alb` · `ebs` 모두 `True`, 노드 풀 `general-purpose`(앱) · `system`(시스템) |
| 4/4 kubeconfig | `aws eks update-kubeconfig --alias iot-eks` | WSL `kubectl`이 **IAM 자격 증명으로 토큰을 받아** 접속한다 (인증서 파일 복사 없음) |

> `No resources found` 2줄은 **노드도 Pod도 아직 없다**는 뜻이다. Auto Mode는 돌릴 Pod가 없으면 노드를 만들지 않는다. CoreDNS · CNI · kube-proxy 같은 구성 요소도 Auto Mode는 **Pod가 아니라 노드의 시스템 프로세스**로 돌리므로 `kube-system`이 비어 있다 (step3에서는 `kube-system`에 calico · coredns · kube-proxy Pod가 있었다). 노드 1대나 Pod 몇 개가 보여도 정상.

> 클러스터를 만든 IAM 사용자에게는 **생성 시점에 관리자 권한(access entry)**이 자동으로 붙는다. 그래서 별도 설정 없이 WSL에서 바로 접속된다.

---

## 5. 콘솔에서 보기

다음 화면을 열어 본다 (그림을 남긴다).

| 화면 | 볼 것 |
| --- | --- |
| EKS > Clusters > `iot-eks` > Overview | Status **Active**, Kubernetes version **1.36**, **EKS Auto Mode Enabled** |
| EKS > `iot-eks` > Compute | Built-in node pools `general-purpose` · `system`, 노드 0 ~ 1대 |
| EKS > `iot-eks` > Networking | VPC `iot-step4-vpc`, 서브넷 2개(사설), API 엔드포인트 **Public and private** |
| CloudFormation > Stacks > `iot-step4-vpc` > Resources | VPC · 서브넷 4 · NAT 2 · EIP 2 · 라우트 테이블 |

실제(11/24) 콘솔에서 본 것:

| 화면 | 실제 값 | 뜻 |
| --- | --- | --- |
| 클러스터 정보 | 활성 · 1.36 · **2027년 8월 2일까지 표준 지원** · 플랫폼 eks.19 | 표준 지원이 끝나기 전에 업그레이드하면 연장 지원 요금이 없다 |
| 클러스터 구성 | EKS 자율 모드 **활성화됨**, 노드 IAM 역할 `iot-step4-eks-node-role`, 인증 모드 **EKS API**, 삭제 방지 비활성화 | 삭제 방지가 꺼져 있어 4.9에서 바로 지울 수 있다 |
| 노드 구성 | 노드 풀 `general-purpose` · `system` (내장, 준비 완료), 노드 클래스 `default` | 노드는 아직 0대 |
| 네트워킹 | 서브넷 2개(사설), **서비스 IPv4 범위 `172.20.0.0/16`**, 엔드포인트 **퍼블릭 및 프라이빗**(허용 `0.0.0.0/0`), **Gateway API CRD 관리: 비관리형** | 서비스 주소는 step3 `10.96.0.0/12`과 다르다. API 엔드포인트는 어디서든 열리지만 IAM 인증이 있어야 들어온다. Gateway API는 4.2에서 관리형으로 바꾼다 |
| CloudFormation | 리소스 22개 모두 `CREATE_COMPLETE` (NAT 2 · EIP 2 · IGW · 라우트 등) | |

---

## 6. 노드가 저절로 생기는지 (`node-test.sh`)

ECR의 `iot-simulator` 이미지로 **대기만 하는 Pod 2개**를 배포한다. 놓일 노드가 없으니 Auto Mode가 노드를 만들고, 노드는 **아무 설정 없이 ECR에서 이미지를 받는다**. 확인 뒤 지운다.

```bash
bash infra/step4/eks/node-test.sh
```

**이렇게 보이면 성공** — Pod가 `Pending` → **`Running Running`**, 노드가 **새로 생기고**(NODEPOOL `general-purpose`), Pod IP가 **`10.0.x.x`(VPC 주소)**, 이벤트에 **`Pulled` ... `dkr.ecr`**. 실제(11/24):

```txt
== 1/4 지금 노드 (Pod가 없으면 0 ~ 1대)
  NAME                   STATUS  TYPE         ZONE              NODEPOOL
No resources found

== 2/4 테스트 Pod 2개 배포 (111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-simulator:eeb9afa)
배포함 → Pod가 Pending이면 Auto Mode가 노드를 만든다 (1 ~ 3분)
  0m09s  Pod: Pending Pending
  0m27s  Pod: Pending Pending
  0m44s  Pod: Pending Pending
  1m02s  Pod: Running Running

== 3/4 결과 (1m02s)
  NAME                   STATUS  TYPE         ZONE              NODEPOOL
  i-02149491f8babb2ae    Ready   c5a.large    ap-northeast-2b   general-purpose

POD                         STATUS    NODE                  IP
node-test-8587fc8d7-4w7hx   Running   i-02149491f8babb2ae   10.0.198.33
node-test-8587fc8d7-d5ts5   Running   i-02149491f8babb2ae   10.0.198.32

이벤트 (노드 생성 → 배치 → ECR에서 받기):
  Nominated         Pod should schedule on: nodeclaim/general-purpose-dq65r
  Nominated         Pod should schedule on: nodeclaim/general-purpose-dq65r
  FailedScheduling  no nodes available to schedule pods
  FailedScheduling  no nodes available to schedule pods
  Scheduled         Successfully assigned iot-node-test/node-test-8587fc8d7-4w7hx to i-02149491f8babb2ae
  Scheduled         Successfully assigned iot-node-test/node-test-8587fc8d7-d5ts5 to i-02149491f8babb2ae
  Pulled            Successfully pulled image "111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-simulator:eeb9afa"
  Pulled            Successfully pulled image "111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-simulator:eeb9afa"

== 4/4 테스트 지우기
지움      namespace iot-node-test
노드는 Pod가 없으면 몇 분 뒤 Auto Mode가 줄인다 (bash infra/step4/eks/status.sh 로 확인)
```

| 보이는 것 | 뜻 | step3에서는 |
| --- | --- | --- |
| `Pending` → 노드 생김 → `Running` | Pod를 놓을 곳이 없으면 Auto Mode가 **Pod 요청(CPU 250m · 메모리 256Mi × 2)에 맞는 EC2**를 골라 만든다 | `create-cluster.sh`로 t3.medium 3대를 직접 만들고 `kubeadm join` (3.1 ~ 3.3) |
| TYPE (예: `c6a.large`) | 인스턴스 유형도 Auto Mode가 고른다 (내 화면과 다를 수 있다) | 직접 정함 |
| `Pulled ... dkr.ecr` | 노드 역할의 `AmazonEC2ContainerRegistryPullOnly`로 **설정 없이** 받는다 | 노드 역할 + `ecr-credential-provider` 설치 · kubelet 설정 (4.0.3) |
| Pod IP `10.0.x.x` | Pod가 **VPC 주소**를 받는다 (VPC CNI 내장) | Calico 오버레이 `10.244.x.x` (3.4) |
| 지운 뒤 노드가 줄어듦 | 쓰지 않는 노드는 Auto Mode가 정리한다 → 요금도 줄어든다 | 노드는 직접 `stop-step.sh`로 정지 |
| `FailedScheduling no nodes available` 2줄 | 노드가 아직 준비되기 전에 스케줄러가 남긴 기록. 바로 앞 `Nominated`(Auto Mode가 만들 노드 `general-purpose-dq65r`에 놓일 예정)과 함께 보면 **정상 흐름**이다 | - |
| 실제: `c5a.large` · `ap-northeast-2b` · `10.0.198.x` | Pod 요청 500m · 512Mi에 맞춰 2 vCPU짜리 노드 1대, Pod IP는 2b의 사설 서브넷(`10.0.192.0/18`) 주소 | - |

> 노드 이름이 `i-...`(EC2 인스턴스 ID)다. Auto Mode 노드에는 **SSH로 접속할 수 없고**(읽기 전용 OS), 최대 21일마다 새 노드로 교체된다. 노드에 들어가서 고치는 대신 `kubectl logs` · `describe`로 본다.

---

## 7. EKS가 대신하는 일 (step3 ↔ EKS)

step3에서 **직접 구축한 것**이 EKS Auto Mode에서 어디로 갔는지 정리한다.

| 영역 | step3 (EC2 3대 · kubeadm, 직접 구축) | EKS Auto Mode (운영) | 확인 |
| --- | --- | --- | --- |
| Control Plane | `kubeadm init`, apiserver · etcd · 스케줄러 · 인증서를 cp 노드에서 직접 운영 (3.2) | **AWS가 운영**. 서버가 보이지 않고 버전만 고른다 | 4장 `1.36`, cp 노드 없음 |
| 노드 만들기 · 붙이기 | EC2 3대 · VPC · 보안 그룹을 스크립트로 만들고 `kubeadm join` (3.1 · 3.3) | **Pod 요청에 맞춰 Auto Mode가 생성 · 교체 · 정리** (최대 21일마다 교체) | 6장 노드 생김 · 줄어듦 |
| 노드 OS · 런타임 | Rocky 9, containerd · kubelet 설치와 설정 (3.2) | Auto Mode 전용 OS (읽기 전용, SSH 없음), 패치는 노드 교체로 | 6장 노드 이름 `i-...` |
| Pod 네트워크 · DNS | Calico 설치, IPIP 오버레이 `10.244.0.0/16`, CoreDNS · kube-proxy Pod (3.2 · 3.4) | **VPC CNI · CoreDNS · kube-proxy 내장** (노드의 시스템 프로세스), Pod가 VPC 주소를 받는다 | 4장 `kube-system` 비어 있음, 6장 Pod IP `10.0.x.x` |
| 외부 노출 | Envoy Gateway 설치 + NodePort 30080 + 보안 그룹 내 IP만 (3.8) | **ALB 컨트롤러 내장** (Gateway API → ALB) | 4.2 · 4.3 |
| 스토리지 | local-path-provisioner 설치, 노드 디스크 폴더 (3.7) | **EBS 프로비저너 내장**. StorageClass는 직접 만든다 | 4.2 · 4.4 |
| 이미지 pull | 노드 역할 + `ecr-credential-provider` 설치 · kubelet 설정 (4.0.3) | 노드 역할 정책 하나로 끝 | 6장 `Pulled ... dkr.ecr` |
| AWS 자격 증명 | IAM 사용자 키를 Secret에 (3.5 · 3.6) | **Pod Identity 에이전트 내장** → 키 없이 역할 | 4.2 |
| 지표 (`kubectl top`) | metrics-server 설치 (3.10) | 여전히 직접 설치 (EKS add-on으로 한 줄) | 4.7 |
| kubectl 접속 | `ssh cp` 후 cp에서 (admin.conf) | WSL에서 **IAM 인증** (access entry) | 4장 4/4 |
| 켜고 끄기 | `start-cluster.sh` · `stop-step.sh` (정지하면 요금 없음, 공인 IP 바뀜) | **정지 기능 없음** → 쓰는 동안 시간당 요금, 다 쓰면 삭제 (4.9) | 8장 |

**EKS를 써도 우리가 하는 일** (책임 경계):

| 영역 | 우리가 할 일 | 단계 |
| --- | --- | --- |
| 네트워크 | VPC · 서브넷 · NAT 구성 (템플릿 선택), 클러스터 설정 | 4.1 |
| 앱 | 이미지 · chart · 설정 값, 복제본 · PDB · readiness (노드가 언제든 교체되므로 **필수 전제**) | 4.3 · 4.6 |
| 권한 | Pod Identity 역할 · 최소 권한 | 4.2 |
| 데이터 | StorageClass 선언, 상태는 클러스터 밖(DynamoDB) | 4.2 · 4.4 |
| 비용 | 자원 확인 · 삭제 순서 (객체를 먼저 지워야 ALB · EBS가 같이 지워진다) | 4.9 |

---

## 8. 켜 두는 동안: 상태와 요금 (`status.sh`)

EKS는 4.x 동안 켜 둔다. 시간당 요금이 나가는 자원은 이 명령으로 본다.

```bash
bash infra/step4/eks/status.sh
```

**이렇게 보이면 성공** — 클러스터 **`ACTIVE 1.36`**, NAT **2개**, 탄력적 IP **2개**, 로드밸런서 **0개**(4.3 전), 노드는 6장 뒤 몇 분 지나면 **0개**로 줄어든다. 실제(11/24):

```txt
== 클러스터
iot-eks                ACTIVE	1.36
iot-step4-vpc          vpc-04db11a86aedfc887

== 시간당 요금이 나가는 자원
노드 (EC2)             0대
EBS (PV)               0개
NAT 게이트웨이         2개
로드밸런서             0개
탄력적 IP (NAT)        2개
```

| 항목 | 요금 (서울, 대략) | 4.1 끝 상태 |
| --- | --- | --- |
| EKS 클러스터 | 시간당 약 $0.10 | 계속 |
| NAT 게이트웨이 2개 | 개당 시간당 약 $0.06 + 처리 데이터 | 계속 |
| 공인 IPv4 (NAT 탄력적 IP 2개) | 개당 시간당 약 $0.005 | 계속 |
| 노드 | 인스턴스 요금 + Auto Mode 관리 요금 | Pod가 없으면 0대 |
| **합계 (앱 없음)** | **시간당 약 $0.23, 하루 약 $5.5** | 앱을 올리면(4.3) 노드 · ALB만큼 더 |

> 금액은 대략값이다. 4.9에서 청구서(Cost Explorer)로 실제 금액을 확인한다.

---

## 9. 문제 해결

| 증상 | 원인 | 해결 |
| --- | --- | --- |
| 3장 `안됨 aws CLI 1.x` 또는 2.22 미만 | 오래된 aws CLI | AWS CLI v2 설치 문서대로 업데이트: `curl -sSLo /tmp/awscliv2.zip https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip && cd /tmp && unzip -qo awscliv2.zip && sudo ./aws/install --update && cd -` |
| 3장 `부족 VPC` · `부족 탄력적 IP` | 계정 한도 | 쓰지 않는 VPC · 탄력적 IP를 정리하거나 Service Quotas에서 한도 증가 요청 |
| 2장 `sha256sum: WARNING ... did NOT match` | 다운로드가 깨짐 | 다시 실행 |
| 4장 2/4 `ROLLBACK_COMPLETE` | 스택 생성 실패 (한도 · 권한) | 콘솔 CloudFormation > `iot-step4-vpc` > Events에서 첫 `CREATE_FAILED` 이유 확인 → `aws cloudformation delete-stack --stack-name iot-step4-vpc` 후 다시 |
| 4장 3/4 `InvalidParameterException ... compute-config` | aws CLI가 Auto Mode 옵션을 모른다 | 위의 aws CLI 업데이트 |
| 4장 3/4 `AccessDenied ... iam:PassRole` | 내 IAM 사용자에게 역할 전달 권한 없음 | 관리자 권한 사용자로 실행 |
| 4장 3/4 `FAILED` | 서브넷 · 역할 문제 | `aws eks describe-cluster --name iot-eks --query cluster.health` 확인 → `aws eks delete-cluster --name iot-eks` 후 다시 |
| 4장 4/4 `You must be logged in to the server (Unauthorized)` | 클러스터를 만든 사용자와 지금 aws 사용자가 다르다 | `aws sts get-caller-identity`가 4장을 실행한 사용자인지 확인 |
| 6장 10분이 지나도 `Pending` | 노드를 못 만든다 (한도 · 서브넷) | `kubectl --context iot-eks describe pod -n iot-node-test` 의 Events, `kubectl --context iot-eks get nodeclaims` |
| 6장 `ErrImagePull` · `ImagePullBackOff` | 이미지 태그가 ECR에 없거나 노드 역할 정책 누락 | `aws ecr describe-images --repository-name iot-simulator`, 역할 `iot-step4-eks-node-role`에 `AmazonEC2ContainerRegistryPullOnly` |
| `kubectl`이 EC2 클러스터를 가리킬까 걱정 | - | EKS 스크립트는 모두 `--context iot-eks`로 고정. EC2 클러스터는 지금처럼 `ssh cp`로만 쓴다 |

> **지우기**는 4.9에서 순서대로 한다 (클러스터 → VPC 스택 → 역할). 중간에 지워야 하면 `aws eks delete-cluster --name iot-eks` → 클러스터가 목록에서 사라진 뒤 `aws cloudformation delete-stack --stack-name iot-step4-vpc`.

---

## 10. 결과 요약

| 확인 | 결과 | 장 |
| --- | --- | --- |
| 도구 | WSL `kubectl` 1.36 · `helm` v4.3.1 | 2장 |
| 점검 | aws CLI · 한도 · 이름 충돌 통과 | 3장 |
| 클러스터 | `iot-eks` **ACTIVE** · 1.36 · Auto Mode(노드 · ALB · EBS) · STANDARD | 4장 |
| VPC | `iot-step4-vpc` 10.0.0.0/16, 가용 영역 2개, 공용 · 사설 2개씩, NAT 2개 | 4장 |
| 접속 | WSL context `iot-eks` (IAM 인증) | 4장 |
| 노드 | Pod를 배포하니 **Auto Mode가 노드를 만들고**, ECR에서 **설정 없이** 받았다. Pod IP는 VPC 주소 | 6장 |
| EKS가 대신하는 일 | Control Plane · 노드 · CNI · 노출 · 스토리지 · ECR 인증 · 자격 증명 | 7장 |

### 상태 (시작 → 끝)

| 항목 | 시작 (4.0 끝) | 끝 (4.1) |
| --- | --- | --- |
| EKS | 없음 | **`iot-eks` ACTIVE (켜 둠)** |
| VPC | step3 VPC만 | + **`iot-step4-vpc` (10.0.0.0/16)** |
| WSL 도구 | aws · docker | + **kubectl · helm** |
| EC2 개발 클러스터 | 정지 | 정지 (그대로) |
| 앱 | EC2 release `iot` REVISION 7 | 그대로 (EKS에는 4.3에서) |

### 실제 실행 결과 (11/24)

| 항목 | 결과 |
| --- | --- |
| 실행 날짜 | 2026-11-24 (KST 10 ~ 11시) |
| 2장 도구 | kubectl **v1.36.6** · helm **v4.3.1** (sha256 확인) |
| 3장 aws CLI · 한도 | aws CLI **2.40.0**, VPC 1/5 · 탄력적 IP 0/5, 이름 충돌 없음 → **점검 통과** |
| 4장 VPC 걸린 시간 · 클러스터 걸린 시간 | VPC **2분 59초**, 클러스터 약 **13분** (전체 16분 10초) |
| 4장 클러스터 표 | **ACTIVE · 1.36 · autoMode/alb/ebs True · STANDARD**, 노드 풀 2개 · 노드 0대 |
| 5장 콘솔 | 표준 지원 2027-08-02까지, 서비스 범위 172.20.0.0/16, Gateway API CRD **비관리형**(4.2에서 변경), 스택 리소스 22개 |
| 6장 노드 생성까지 시간 · 인스턴스 유형 · 가용 영역 | **1분 2초**, **c5a.large**, **ap-northeast-2b** (노드 0 → 1) |
| 6장 Pod IP · ECR Pulled | **10.0.198.32 · .33** (VPC 주소), ECR `iot-simulator:eeb9afa` **Pulled 2번** |
| 8장 시간당 자원 | 노드 **0대**(테스트 뒤 정리됨), EBS 0, NAT 2, 로드밸런서 0, 탄력적 IP 2 |

다음 단계: **4.2 클러스터 기본 설정** — StorageClass `ebs`, Gateway API(관리형) · GatewayClass, 기존 AWS 자원에 대한 Pod Identity.
