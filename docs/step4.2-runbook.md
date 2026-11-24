# step4.2 클러스터 기본 설정

4.1에서 만든 EKS `iot-eks`에 **앱을 올리기 전 클러스터 수준의 준비**를 한다. StorageClass `ebs`를 만들고, Gateway API(관리형)를 켜서 GatewayClass `eks`를 만들고, step3의 IAM 사용자 키 Secret 대신 **Pod Identity**(앱별 IAM 역할)를 연결한다. 마지막으로 namespace `iot`와 chart 밖 설정(인증서 Secret · ConfigMap · verify PVC)을 EKS용으로 만든다. chart 수정과 앱 배포는 4.3에서 한다.

| 이번에 하는 것 | 결과 |
| --- | --- |
| `setup-storage.sh` | StorageClass **`ebs`** (gp3 · 암호화 · WaitForFirstConsumer) = **기본 클래스** |
| `setup-gateway.sh` | 클러스터 설정 **Gateway API CRD 관리 = 관리형** (CLI) · CRD 12개 · GatewayClass **`eks` Accepted=True** |
| `create-app-config.sh` | namespace **`iot`**, Secret `iot-device-cert`, ConfigMap `iot-aws`, PVC `verify-results`(**`ebs`**, Pending). **키 Secret 2개는 만들지 않는다** |
| `create-pod-identity.sh` | 역할 **`iot-step4-sensor-worker-role` · `iot-step4-dashboard-api-role`** (step3 정책 그대로) + 연결 2개 |
| `pod-identity-test.sh` | 연결된 SA는 **assumed-role** · 허용 호출 성공 · 허용 안 된 호출 **거부**, 연결 없는 SA는 **자격 증명 없음** |
| `check-cluster.sh` | 위 전체 **됨** + metrics-server 확인만 (없으면 4.7) |

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. 명령은 **모두 WSL**에서, **레포 맨 위(`~/iot-cloud/iot-app`)**에서 실행한다.
- 상자마다 **"이렇게 보이면 성공"** 출력이 있다. 다르면 11. 문제 해결에서 같은 증상을 찾는다.
- 스크립트는 **여러 번 실행해도 된다** (있으면 `있음`, 없으면 `만듦`). 중간에 끊겨도 같은 명령을 다시 실행한다. **EC2 개발 클러스터는 정지 상태로 둔다.**

> **이 문서의 출력은 11/24 실제 실행 결과다** (화면 그림과 같다). 결과는 12장 끝 표에 모았다.<br />
> 6장 `pod-identity-test.sh`는 실행 뒤 판정 한 줄을 고쳤다 (SQS의 거부 응답 `NonExistentQueue`도 거부로 본다 → 6장 설명). 출력은 고친 스크립트 기준이다.<br />
> 계정 ID는 `111122223333`으로 바꿔 적었다. 연결 ID · 시각은 내 화면과 다르다. **굵은 글자**가 같으면 성공이다.<br />
> 화면 그림을 노션에 올릴 때 **계정 ID는 가린다.**

---

## 목차

- 0장 시작 전에
- 1장 만드는 것
- 2장 StorageClass ebs (`setup-storage.sh`)
- 3장 Gateway API와 GatewayClass (`setup-gateway.sh`)
- 4장 namespace iot와 chart 밖 설정 (`create-app-config.sh`)
- 5장 Pod Identity 역할과 연결 (`create-pod-identity.sh`)
- 6장 Pod Identity 확인 (`pod-identity-test.sh`)
- 7장 전체 확인 (`check-cluster.sh`)
- 8장 콘솔에서 보기
- 9장 step3에서 직접 한 것 ↔ EKS
- 10장 요금
- 11장 문제 해결
- 12장 결과 요약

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
| 최신 코드 | `ls infra/step4/eks` | 4.1 파일 + **`check-cluster.sh  create-app-config.sh  create-pod-identity.sh  gatewayclass-eks.yaml  pod-identity-test.sh  pod-identity-trust.json  setup-gateway.sh  setup-storage.sh  storageclass-ebs.yaml`** |
| 4.1 클러스터 | `aws eks describe-cluster --name iot-eks --query cluster.status --output text` | **`ACTIVE`** |
| kubectl 접속 | `kubectl --context iot-eks get nodepools` | **`general-purpose` · `system`** (READY `True`) |
| EC2 개발 클러스터 | `aws ec2 describe-instances --filters Name=tag:Project,Values=step3 --query 'Reservations[].Instances[].State.Name' --output text` | **`stopped stopped stopped`** (켜져 있으면 `bash infra/step3/stop-step.sh`) |
| step3 값 폴더 | `ls ~/.iot-step3/certs ~/.iot-step3/aws.env` | `AmazonRootCA1.pem  device.pem.crt  private.pem.key` 와 `aws.env` (4장에서 쓴다) |
| step3 AWS 자원 | `aws sqs get-queue-url --queue-name iot-ingest-queue --query QueueUrl --output text` | `https://sqs.ap-northeast-2.amazonaws.com/111122223333/iot-ingest-queue` (6장에서 부른다) |

> EC2 클러스터와 EKS는 같은 SQS · DynamoDB · SNS를 쓴다. 두 곳에서 앱이 같이 돌면 큐 메시지를 나눠 가져가므로 **앱은 한 클러스터에서만** 돌린다. 4.2도 EKS에 앱을 올리지 않지만 EC2는 계속 정지 상태로 둔다.

---

## 1. 만드는 것

```txt
 EKS iot-eks (Auto Mode) ─────────────────────────────────────────────── 클러스터 단위 (chart 밖)
 │  StorageClass ebs (기본)      → 4.3: PVC가 생기면 Auto Mode가 EBS gp3를 만든다
 │  Gateway API CRD (AWS 관리)  + GatewayClass eks → 4.3: Gateway를 만들면 Auto Mode가 ALB를 만든다
 │
 ├── namespace iot ─────────────────────────────────────────────────── chart 밖 (kubectl)
 │     Secret iot-device-cert · ConfigMap iot-aws · PVC verify-results (ebs, Pending)
 │     ServiceAccount sensor-worker · dashboard-api · web · verify   ← 4.3에서 chart가 만든다
 │
 └── Pod Identity 연결 (EKS API에 저장) ────────────────────────────── AWS 쪽
       iot/sensor-worker  → IAM 역할 iot-step4-sensor-worker-role  (SQS 받기 · SNS 보내기 · DynamoDB 쓰기)
       iot/dashboard-api  → IAM 역할 iot-step4-dashboard-api-role  (DynamoDB 읽기)
       iot/verify · iot/web → 연결 없음 (AWS를 부르지 않는다)
```

| 자원 | 이름 | 만드는 곳 | 관리 | 요금 |
| --- | --- | --- | --- | --- |
| StorageClass | `ebs` | `setup-storage.sh` | kubectl (chart 밖) | 없음 (볼륨이 생겨야 나간다) |
| 클러스터 설정 | Gateway API CRD 관리 = 관리형 | `setup-gateway.sh` | aws CLI | 없음 |
| GatewayClass | `eks` | `setup-gateway.sh` | kubectl (chart 밖) | 없음 (ALB는 4.3) |
| namespace | `iot` | `create-app-config.sh` | kubectl (`deploy/raw/00-namespace.yaml`) | 없음 |
| Secret · ConfigMap | `iot-device-cert` · `iot-aws` | `create-app-config.sh` | kubectl (값은 `~/.iot-step3/`) | 없음 |
| PVC | `verify-results` (ebs, 1Gi) | `create-app-config.sh` | kubectl (`deploy/kubectl/pvc-verify-results-eks.yaml`) | 4.3에서 EBS가 생기면 **용량당** |
| IAM 역할 | `iot-step4-sensor-worker-role` · `iot-step4-dashboard-api-role` | `create-pod-identity.sh` | aws CLI | 없음 |
| Pod Identity 연결 | `iot/sensor-worker` · `iot/dashboard-api` | `create-pod-identity.sh` | aws CLI (EKS API) | 없음 |

| 정한 값 | 이유 |
| --- | --- |
| StorageClass를 **chart 밖** | 클러스터 단위 자원이다. chart를 지우고 다시 깔아도 남아야 한다 (step3의 local-path도 chart 밖이었다) |
| verify PVC를 **EKS용 파일로 따로** (`pvc-verify-results-eks.yaml`) | step3 파일과 `storageClassName`만 다르다. 기본 클래스에 맡기면 클러스터마다 결과가 달라지고, sed로 바꾸면 Git 파일과 클러스터 내용이 달라진다 → **Git 파일 = 들어간 것** |
| reclaimPolicy 기본값 **Delete** | step3와 같다 (PVC를 지우면 볼륨도 지워진다). 데이터 유지는 4.4에서 다시 정한다 |
| Gateway API를 **CLI로** 켠다 | 강의는 콘솔(네트워크 탭 > 관리 > Gateway API CRD 관리 > 관리형). AWS 문서에 같은 설정의 CLI(`update-cluster-config`)가 있다 → 복사 · 붙여 넣기로 재현된다. 콘솔 절차는 11장에 예비로 둔다 |
| CRD **관리형** | 이 클러스터에는 다른 Gateway API 구현체가 없다. AWS가 CRD 설치 · 업그레이드를 맡는다 (step3에서는 Envoy Gateway chart가 CRD를 넣었다) |
| Pod Identity 역할은 **앱 2개만** | verify(시뮬레이터)는 `requirements.txt`가 paho-mqtt · PyYAML뿐 (boto3 없음) → MQTT 인증서 + HTTP만 쓴다. web은 nginx. step3에서도 두 앱만 키가 있었다 |
| 권한 = **step3 정책 파일 그대로** | `infra/step3/aws/iam/<앱>.json`의 `REGION` · `ACCOUNT_ID`만 채운 **인라인 정책**. 최소 권한을 3.5에서 이미 정했다. 인라인이라 역할을 지우면 같이 지워진다 (4.9) |
| 역할 이름 `iot-step4-<앱>-role`, 태그 `Organization=iot` · `Project=step4` | 4.1 규칙과 같다. 4.9에서 우리 것만 골라 지운다 |
| ConfigMap `iot-aws`에 **AWS_REGION을 넣지 않는다** | chart의 ConfigMap `iot-app-config`에 이미 `AWS_REGION` · `AWS_DEFAULT_REGION`이 있고 앱(boto3)이 그 값을 쓴다. Auto Mode Pod는 IMDS로 리전을 못 읽으므로 **이 값은 꼭 필요하다** (지우면 안 된다) |
| metrics-server는 **확인만** | 4.7(자동 확장)에서 다룬다 |

---

## 2. StorageClass ebs (`setup-storage.sh`)

EKS Auto Mode에는 EBS 기능이 내장되어 있지만 **StorageClass는 만들어 주지 않는다**. 직접 만들고 **기본 클래스**로 표시한다.

```bash
bash infra/step4/eks/setup-storage.sh
```

**이렇게 보이면 성공** — **`만듦 storageclass/ebs`**(두 번째부터 `있음`), 목록에 **`ebs (default)` · `ebs.csi.eks.amazonaws.com` · `WaitForFirstConsumer`**, 마지막 **`기본 클래스 ebs 하나 → 확인`**. 실제(11/24):

```txt
== 1/2 StorageClass ebs
만듦      storageclass/ebs

== 2/2 StorageClass 목록 (기본 클래스 = (default))
NAME            PROVISIONER                 RECLAIMPOLICY   VOLUMEBINDINGMODE      ALLOWVOLUMEEXPANSION   AGE
ebs (default)   ebs.csi.eks.amazonaws.com   Delete          WaitForFirstConsumer   false                  2s
gp2             kubernetes.io/aws-ebs       Delete          WaitForFirstConsumer   false                  43m
기본 클래스 ebs 하나 → 확인
```

| 보이는 것 | 뜻 |
| --- | --- |
| `(default)` | `storageClassName`을 적지 않은 PVC가 이 클래스를 쓴다 |
| `ebs.csi.eks.amazonaws.com` | Auto Mode의 EBS 기능. 드라이버를 설치하지 않았다 (step3에서는 local-path-provisioner를 직접 설치) |
| `Delete` | PVC를 지우면 EBS 볼륨도 지워진다 |
| `WaitForFirstConsumer` | Pod가 놓일 노드가 정해진 뒤 **그 노드의 가용 영역에** 볼륨을 만든다. 먼저 만들면 볼륨과 Pod의 가용 영역이 어긋날 수 있다 |
| `gp2` (`kubernetes.io/aws-ebs`, 43m) | 클러스터를 만들 때 EKS가 넣어 둔 **예전 방식** 클래스. 기본 클래스가 아니므로 우리 PVC(`ebs`를 지정하거나 기본 클래스를 쓰는 것)와 상관없다. 그대로 둔다 |

파일 내용 (`infra/step4/eks/storageclass-ebs.yaml`, 강의 Gallery 실습과 같은 값):

```yaml
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: ebs
  annotations:
    storageclass.kubernetes.io/is-default-class: "true"
provisioner: ebs.csi.eks.amazonaws.com
volumeBindingMode: WaitForFirstConsumer
parameters:
  type: gp3
  encrypted: "true"
```

> step3의 local-path는 **노드 디스크의 폴더**라서 그 노드에 묶였다 (노드가 없어지면 데이터도 없어진다). EBS는 **가용 영역에 묶인 디스크**라서 노드가 바뀌어도 같은 가용 영역의 새 노드에 다시 붙는다. Auto Mode는 노드를 수시로 교체하므로 이 차이가 중요하다. 대신 다른 가용 영역의 노드에는 붙지 않는다 → 4.6.

---

## 3. Gateway API와 GatewayClass (`setup-gateway.sh`)

클러스터 설정에서 **Gateway API CRD 관리를 관리형**으로 바꾸고(AWS가 CRD를 설치), Auto Mode의 ALB 컨트롤러를 지정하는 **GatewayClass `eks`**를 만든다. **3 ~ 10분** 걸린다. 4.1 끝(11/24 콘솔)에서는 **비관리형**이었다 → 이 스크립트가 관리형으로 바꾼다.

```bash
bash infra/step4/eks/setup-gateway.sh
```

**이렇게 보이면 성공** — 1/4 **`Successful`** → **`바꿈 gatewayApi.crds.managed = True`**, 2/4 CRD 목록 **표준 9개 · AWS 확장 3개**, 3/4 **`condition met`**, 4/4 **`eks  eks.amazonaws.com/gateway-alb  True`**. 실제(11/24):

```txt
== 1/4 클러스터 설정: Gateway API CRD 관리 = 관리형
바꾸는 중 ... (update 25352ff6-b697-3949-9bd4-987bdac3ff6e, 클러스터 상태 Updating → Active)
  0m05s  InProgress
  0m26s  InProgress
  0m47s  InProgress
  1m08s  InProgress
  1m28s  InProgress
  1m50s  InProgress
  2m11s  InProgress
  2m32s  Successful
바꿈      gatewayApi.crds.managed = True (2m34s)

== 2/4 Gateway API CRD
  gatewayclasses.gateway.networking.k8s.io
  gateways.gateway.networking.k8s.io
  grpcroutes.gateway.networking.k8s.io
  httproutes.gateway.networking.k8s.io
  listenerruleconfigurations.gateway.k8s.aws
  listenersets.gateway.networking.k8s.io
  loadbalancerconfigurations.gateway.k8s.aws
  referencegrants.gateway.networking.k8s.io
  targetgroupconfigurations.gateway.k8s.aws
  tcproutes.gateway.networking.k8s.io
  tlsroutes.gateway.networking.k8s.io
  udproutes.gateway.networking.k8s.io
표준 gateway.networking.k8s.io 9개 · AWS 확장 gateway.k8s.aws 3개

== 3/4 GatewayClass eks
만듦      gatewayclass/eks
Accepted=True 기다리는 중 (최대 3분) ...
gatewayclass.gateway.networking.k8s.io/eks condition met

== 4/4 결과 (2m41s)
NAME   CONTROLLER                      ACCEPTED   AGE
eks    eks.amazonaws.com/gateway-alb   True       3s
ALB는 아직 없다 → 4.3에서 Gateway를 만들 때 Auto Mode가 만든다
```

두 번째부터는 1/4가 **`있음 gatewayApi.crds.managed = True`**, 3/4가 **`있음 gatewayclass/eks`**로 나온다.

| 단계 | 하는 일 | 보이는 것의 뜻 |
| --- | --- | --- |
| 1/4 (실제 2분 34초) | `aws eks update-cluster-config --kubernetes-network-config '{"elasticLoadBalancing":{"enabled":true,"gatewayApi":{"crds":{"managed":true}}}}'` | 강의의 콘솔 "Gateway API CRD 관리 → 관리형"과 **같은 설정**. 4.1에서 켠 ALB 기능(`enabled:true`)은 그대로 두고 Gateway API만 더한다. 설정을 바꾸는 동안 클러스터는 계속 동작한다 |
| 2/4 | CRD가 들어왔는지 본다 | `gateway.networking.k8s.io` = Gateway API 표준(Gateway · HTTPRoute 등), `gateway.k8s.aws` = ALB 속성을 정하는 AWS 확장(4.3의 `LoadBalancerConfiguration`) |
| 3/4 | `gatewayclass-eks.yaml` 적용 후 `Accepted` 대기 | GatewayClass는 만든 뒤 쓸 수 있기까지 잠깐 걸린다 → 다른 것보다 먼저 만든다. 실제로는 3초 만에 `True` |
| 4/4 | `ACCEPTED True` | Auto Mode의 ALB 컨트롤러(`eks.amazonaws.com/gateway-alb`)가 이 클래스를 맡았다 |

파일 내용 (`infra/step4/eks/gatewayclass-eks.yaml`):

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: GatewayClass
metadata:
  name: eks
spec:
  controllerName: eks.amazonaws.com/gateway-alb
```

설정이 바뀌었는지 aws로 직접 보려면:

```bash
aws eks describe-cluster --name iot-eks --query 'cluster.kubernetesNetworkConfig.elasticLoadBalancing' --output json
```

**이렇게 보이면 성공** — **`"enabled": true`** 와 **`"managed": true`**. 실제(11/24):

```txt
{
    "enabled": true,
    "gatewayApi": {
        "crds": {
            "managed": true
        }
    }
}
```

| 보이는 것 | 뜻 |
| --- | --- |
| `"enabled": true` | 4.1에서 켠 Auto Mode 로드밸런싱 (Service LoadBalancer · Ingress · Gateway를 ALB/NLB로) |
| `"managed": true` | Gateway API CRD를 AWS가 관리한다 (콘솔에서는 **관리형**) |

> step3에서는 Envoy Gateway를 **Helm으로 설치**하고(CRD도 그 chart가 넣었다), GatewayClass `eg`를 만들고, Envoy 프록시 Pod가 NodePort 30080으로 입구가 되었다 (3.8). EKS에서는 설치할 것이 없다. **입구는 Pod가 아니라 ALB**이고, ALB는 4.3에서 Gateway를 만들 때 생긴다.

---

## 4. namespace iot와 chart 밖 설정 (`create-app-config.sh`)

step3의 `deploy/kubectl/create-secrets.sh`(cp에서 `ssh cp`로 실행)를 EKS용으로 바꾼 스크립트다. 값은 레포 밖 **`~/.iot-step3/`**에서 읽고 파일로 남기지 않는다.

```bash
bash infra/step4/eks/create-app-config.sh
```

**이렇게 보이면 성공** — **`만듦`** 4개(namespace · Secret · ConfigMap · PVC), **`안 만듦 secret/aws-...`** 2줄, PVC **`Pending` · `ebs`**. 실제(11/24):

```txt
== 1/3 namespace iot
만듦      namespace/iot

== 2/3 Secret · ConfigMap (값은 /home/python/.iot-step3 에서)
만듦      secret/iot-device-cert   (인증서 3개)
만듦      configmap/iot-aws        (ALERT_TOPIC_ARN · SIM_MQTT_HOST)
안 만듦    secret/aws-sensor-worker (Pod Identity로 대체)
안 만듦    secret/aws-dashboard-api (Pod Identity로 대체)

== 3/3 PVC verify-results (StorageClass ebs)
만듦      pvc/verify-results
NAME             STATUS    VOLUME   CAPACITY   ACCESS MODES   STORAGECLASS   VOLUMEATTRIBUTESCLASS   AGE
verify-results   Pending                                      ebs            <unset>                 1s
Pending 이 정상이다 (WaitForFirstConsumer: 4.3에서 verify Job이 처음 놓일 때 EBS가 생긴다)

== 확인 (값은 보이지 않고 이름 · 개수만)
NAME                     TYPE     DATA   AGE
secret/iot-device-cert   Opaque   3      9s

NAME                DATA   AGE
configmap/iot-aws   2      9s
```

| 보이는 것 | 뜻 |
| --- | --- |
| `namespace/iot` | step3와 같은 파일 `deploy/raw/00-namespace.yaml` |
| `secret/iot-device-cert` DATA `3` | verify Job이 AWS IoT(MQTT)에 붙는 인증서 3개. **4.5에서 Secrets Manager로 옮기기 전까지** 그대로 |
| `configmap/iot-aws` DATA `2` | `ALERT_TOPIC_ARN` · `SIM_MQTT_HOST`. 계정 ID · 엔드포인트라 Git에 넣지 않는다 |
| `안 만듦 secret/aws-...` | step3의 IAM 사용자 키 Secret. EKS에서는 **Pod Identity**가 대신한다 (5 · 6장) |
| PVC `Pending` | 정상. `WaitForFirstConsumer`라 쓰는 Pod가 생겨야 EBS가 만들어지고 `Bound`가 된다 |

verify PVC 파일은 step3와 **`storageClassName` 하나만 다르다**:

| 파일 | 클러스터 | storageClassName |
| --- | --- | --- |
| `deploy/kubectl/pvc-verify-results.yaml` | step3 EC2 (kubeadm) | `local-path` |
| `deploy/kubectl/pvc-verify-results-eks.yaml` | EKS | **`ebs`** |

> 이름이 같으므로(`verify-results`) chart의 verify Job은 그대로 쓴다. verify Job은 `fsGroup: 10001`이라 EBS 볼륨을 붙일 때 그룹이 10001로 바뀌어 root가 아닌 사용자로도 결과 파일을 쓸 수 있다.

---

## 5. Pod Identity 역할과 연결 (`create-pod-identity.sh`)

앱별로 IAM 역할을 만들고, **namespace `iot` + ServiceAccount 이름**에 연결한다. ServiceAccount는 4.3에서 chart가 만들지만, 연결은 **이름으로 먼저** 만들 수 있다.

```bash
bash infra/step4/eks/create-pod-identity.sh
```

**이렇게 보이면 성공** — 앱마다 **`만듦 역할`** · **`넣음 인라인 정책`** · **`만듦 연결`**, 마지막 목록에 **`iot sensor-worker` · `iot dashboard-api`** 2줄. 실제(11/24):

```txt
계정 111122223333 · 리전 ap-northeast-2 · 클러스터 iot-eks

== 1/2 sensor-worker → iot-step4-sensor-worker-role
만듦      역할 iot-step4-sensor-worker-role
넣음      인라인 정책 iot-step4-sensor-worker (= step3 sensor-worker.json)
만듦      연결 iot/sensor-worker (a-a5xty6owxolt1sutm)

== 2/2 dashboard-api → iot-step4-dashboard-api-role
만듦      역할 iot-step4-dashboard-api-role
넣음      인라인 정책 iot-step4-dashboard-api (= step3 dashboard-api.json)
만듦      연결 iot/dashboard-api (a-gub6ibjvtillauvcq)

== 연결 목록 (EKS API에 저장된다. kubectl이 아니라 aws로 본다)
  iot   sensor-worker   a-a5xty6owxolt1sutm
  iot   dashboard-api   a-gub6ibjvtillauvcq
verify · web 은 연결하지 않는다 (AWS를 부르지 않는다)
```

| 단계 | 하는 일 | 보이는 것의 뜻 |
| --- | --- | --- |
| 역할 | 신뢰 정책 `pod-identity-trust.json` = **`pods.eks.amazonaws.com`에 `sts:AssumeRole` · `sts:TagSession`** | EKS Pod Identity만 이 역할을 맡을 수 있다 (`TagSession`은 세션에 클러스터 · namespace · SA 태그를 붙이는 데 쓴다) |
| 인라인 정책 | step3 정책 파일의 `REGION` · `ACCOUNT_ID`를 채워 넣는다 | 권한은 step3와 **똑같다** (바꾸지 않았다). 실행할 때마다 파일 내용으로 다시 넣는다 |
| 연결 | `aws eks create-pod-identity-association --namespace iot --service-account <앱> --role-arn ...` | 이 SA를 쓰는 Pod에 EKS가 역할의 **임시 자격 증명**을 준다 |

권한 비교 (step3 정책 그대로):

| 앱 | 허용 | 6장에서 확인 |
| --- | --- | --- |
| sensor-worker | SQS `iot-ingest-queue` 받기 · 지우기, SNS `iot-alert-topic` 보내기, DynamoDB `iot_thresholds` 읽기 · `iot_sensor_state` GetItem/UpdateItem · 나머지 테이블 PutItem | 허용 `sqs get-queue-url`, 거부 `dynamodb scan iot_sensor_state` (Scan 권한 없음) |
| dashboard-api | DynamoDB `iot_sensor_state` · `iot_thresholds` Scan/GetItem, 나머지 테이블 Query | 허용 `dynamodb scan iot_thresholds`, 거부 `sqs get-queue-url` (SQS 권한 없음) |

연결 목록은 aws로도 볼 수 있다:

```bash
aws eks list-pod-identity-associations --cluster-name iot-eks --query 'associations[].[namespace,serviceAccount]' --output text
```

**이렇게 보이면 성공** — **2줄**. 실제(11/24):

```txt
iot	sensor-worker
iot	dashboard-api
```

| 보이는 것 | 뜻 |
| --- | --- |
| `iot  sensor-worker` · `iot  dashboard-api` | 이 namespace · SA 이름의 Pod가 역할을 받는다 (순서는 상관없다) |
| `verify` · `web` 없음 | 연결하지 않았다 → 이 Pod들은 AWS 자격 증명이 없다 (필요 없다) |

---

## 6. Pod Identity 확인 (`pod-identity-test.sh`)

강의 lab01과 같은 방식이다. AWS CLI 이미지(`public.ecr.aws/aws-cli/aws-cli:2.40.3`)로 **Pod 3개**를 띄우고, Pod 안에서 AWS를 불러 본 뒤 지운다.

| Pod | ServiceAccount | 기대 |
| --- | --- | --- |
| `pi-sensor-worker` | `sensor-worker` (연결됨) | assumed-role, 허용 호출 성공, 허용 안 된 호출 거부 |
| `pi-dashboard-api` | `dashboard-api` (연결됨) | 위와 같다 (권한이 다르다) |
| `pi-none` | `default` (namespace에 원래 있는 SA, 연결 없음) | 자격 증명을 못 얻는다 |

```bash
bash infra/step4/eks/pod-identity-test.sh
```

**이렇게 보이면 성공** — 3/5 연결된 Pod 2개에 **`AWS_CONTAINER_CREDENTIALS_FULL_URI` · `AWS_CONTAINER_AUTHORIZATION_TOKEN_FILE`** · 볼륨 **`eks-pod-identity-token`**, `pi-none`은 **`(없음)`**. 4/5 **`성공` 4개 · `거부` 2개 · `없음` 1개**, 마지막 **`Pod Identity 확인 통과`**. 실제(11/24, 판정을 고친 스크립트 기준):

```txt
== 1/5 준비
있음      연결 iot/sensor-worker → iot-step4-sensor-worker-role
있음      연결 iot/dashboard-api → iot-step4-dashboard-api-role

== 2/5 테스트 Pod 3개 배포 (public.ecr.aws/aws-cli/aws-cli:2.40.3)
만듦      serviceaccount/sensor-worker (테스트 동안만)
만듦      serviceaccount/dashboard-api (테스트 동안만)
배포함    pod/pi-sensor-worker · pi-dashboard-api · pi-none (노드가 없으면 Auto Mode가 만든다, 1 ~ 3분)
Ready     3개

== 3/5 EKS가 Pod에 넣은 것 (매니페스트에는 AWS_REGION 등만 적었다)
  pi-sensor-worker  환경 변수: AWS_CONTAINER_CREDENTIALS_FULL_URI AWS_CONTAINER_AUTHORIZATION_TOKEN_FILE  볼륨: eks-pod-identity-token
  pi-dashboard-api  환경 변수: AWS_CONTAINER_CREDENTIALS_FULL_URI AWS_CONTAINER_AUTHORIZATION_TOKEN_FILE  볼륨: eks-pod-identity-token
  pi-none           환경 변수: (없음)                                                               볼륨: (없음)

== 4/5 Pod 안에서 AWS 부르기
[pi-sensor-worker]
  성공 나는 누구 (sts)                arn:aws:sts::111122223333:assumed-role/iot-step4-sensor-worker-role/eks-iot-eks-pi-sensor--1f431fd2-8070-4d7e-805b-6b070797f7c7
  성공 sqs get-queue-url                  https://sqs.ap-northeast-2.amazonaws.com/111122223333/iot-ingest-queue
  거부 dynamodb scan iot_sensor_state     AccessDenied (정상: 정책에 없다)
[pi-dashboard-api]
  성공 나는 누구 (sts)                arn:aws:sts::111122223333:assumed-role/iot-step4-dashboard-api-role/eks-iot-eks-pi-dashboa-e5889049-feb7-46ce-a372-d365b3006738
  성공 dynamodb scan iot_thresholds       3
  거부 sqs get-queue-url                  NonExistentQueue (정상: SQS는 권한이 없으면 이렇게 답한다)
[pi-none]
  없음 자격 증명 (SA default)         Unable to locate credentials (5초, 정상: 연결 없음)

== 5/5 테스트 지우기
지움      pod 3개 · 테스트 동안 만든 serviceaccount (연결은 남는다 → 4.3에서 chart의 SA가 쓴다)

Pod Identity 확인 통과
(결과 파일 /tmp/pod-identity-test.txt)
```

> 실제 실행 화면(고치기 전 스크립트)은 dashboard-api의 `sqs get-queue-url` 줄이 **`이상`** 으로, 마지막이 **`예상과 다른 결과 1개 → 9장`** 으로 (안내 장 번호도 틀려서 `→ 11장 (4.2 runbook)` 으로 고쳤다) 나왔다. 응답은 `AWS.SimpleQueueService.NonExistentQueue ... The specified queue does not exist or you do not have access to it` 였다. 이것은 **거부가 맞다**: SQS는 권한이 없는 호출자에게 큐가 있는지조차 알려 주지 않으려고 "큐가 없거나 권한이 없다"로 답한다. 큐가 실제로 있다는 것은 바로 위 sensor-worker의 `get-queue-url` 성공으로 확인된다. 그래서 스크립트가 `NonExistentQueue`도 거부로 보도록 고쳤다 (11/24 수정).

| 보이는 것 | 뜻 |
| --- | --- |
| `AWS_CONTAINER_...` 환경 변수 2개 | 매니페스트에 적지 않았다. Pod를 만들 때 **EKS가 연결을 보고 넣었다**. SDK(boto3 · aws CLI)는 이 주소(노드의 Pod Identity 에이전트)에서 자격 증명을 받는다 |
| 볼륨 `eks-pod-identity-token` | chart처럼 `automountServiceAccountToken: false`여도 **Pod Identity용 토큰은 따로** 붙는다. Kubernetes API 토큰과 다르다 (API는 부를 수 없다) |
| `assumed-role/iot-step4-...-role/eks-iot-eks-pi-sensor--<UUID>` | Pod에 키가 없는데 **연결된 역할의 임시 자격 증명**으로 불렀다. 세션 이름 = `eks-<클러스터>-<Pod 이름 앞부분>-<UUID>` (CloudTrail에서 어느 Pod가 불렀는지 보인다) |
| `성공` (허용 호출) | 역할의 인라인 정책(= step3 정책)에 있는 호출 |
| `거부 ... AccessDenied` | 자격 증명은 있지만 **정책에 없는 호출**이라 막혔다 = 최소 권한이 그대로 적용된다 |
| `거부 ... NonExistentQueue` | SQS의 거부 응답. 권한이 없으면 AccessDenied 대신 "큐가 없거나 권한이 없다"로 답한다 (dashboard-api 정책에는 SQS가 없다) |
| `dynamodb scan iot_thresholds  3` | 임계치 항목 수 (step3.5 seed). 계정마다 다를 수 있다 |
| `pi-none ... Unable to locate credentials` | 연결 없는 SA는 아무것도 못 받는다. 노드 역할(IMDS)도 Auto Mode가 막아 두어 쓸 수 없다 |
| 테스트 동안만 만든 SA | 4.3에서 chart가 같은 이름의 SA를 만들 때 "이미 있다"로 막히지 않게 지운다. **연결은 SA를 지워도 남는다** |

> 연결이 Pod에 반영되는 시점은 **Pod를 만들 때**다. 연결보다 먼저 만든 Pod는 다시 만들어야 역할을 받는다 (4.3에서는 연결이 먼저 있으므로 문제없다).

**step3.11 `sa-check.sh`와 비교** (같은 질문: "Pod 안에서 AWS 자격 증명이 어디서 오나"):

| 확인 | step3 (EC2, IAM 사용자 키) | EKS (Pod Identity) |
| --- | --- | --- |
| Pod 안의 키 | `앱 키 (Secret): 있음` — `AWS_ACCESS_KEY_ID` · `AWS_SECRET_ACCESS_KEY`가 환경 변수에 | **없음**. 대신 `AWS_CONTAINER_CREDENTIALS_FULL_URI` (임시 자격 증명을 받는 주소) |
| 자격 증명의 수명 | 장기 키 (직접 바꾸기 전까지 유효) | **임시** (EKS가 자동으로 갱신) |
| 호출 주체 | IAM 사용자 | `assumed-role/iot-step4-<앱>-role/...` |
| 키를 뺐을 때 | `SDK 자격 증명 (키 뺌): 없음` (IMDS 홉 제한으로 노드 역할도 못 받음) | 연결 없는 Pod도 **같다**: `Unable to locate credentials` |
| Kubernetes API 토큰 | 없음 (`automountServiceAccountToken: false`, 3.11) | 그대로 없음. Pod Identity 토큰만 따로 붙는다 |
| 키 관리 | `~/.iot-step3/keys/`에 키 파일, Secret으로 넣고 바꿀 때 다시 넣는다 | 키 파일 · Secret이 없다. **역할과 연결만** 관리 |

> 강의 lab01의 "환경 변수 키가 연결보다 먼저 쓰인다"는 확인은 하지 않았다. 대신 4장에서 **키 Secret을 만들지 않았고**, 7장 `check-cluster.sh`가 키 Secret이 **없는지** 확인한다 (있으면 키가 Pod Identity보다 먼저 쓰인다).

---

## 7. 전체 확인 (`check-cluster.sh`)

2 ~ 6장 결과를 한 번에 본다. 아무것도 바꾸지 않는다.

```bash
bash infra/step4/eks/check-cluster.sh
```

**이렇게 보이면 성공** — 모든 줄 **`됨`**, metrics-server는 `있음` 또는 **`없음`**(둘 다 정상), 마지막 **`4.2 확인 통과`**. 실제(11/24):

```txt
== 1/5 StorageClass
됨    기본 클래스                    ebs
됨    ebs 설정                       ebs.csi.eks.amazonaws.com gp3 WaitForFirstConsumer

== 2/5 Gateway API
됨    CRD 관리 = 관리형              gatewayApi.crds.managed True
됨    CRD gateway.networking.k8s.io  9개
됨    CRD gateway.k8s.aws            3개
됨    GatewayClass eks               eks.amazonaws.com/gateway-alb True

== 3/5 namespace iot 와 chart 밖 설정
됨    namespace iot                  있음
됨    secret/iot-device-cert         있음
됨    configmap/iot-aws              있음
됨    pvc/verify-results             ebs Pending
됨    키 Secret aws-sensor-worker    없음 (Pod Identity)
됨    키 Secret aws-dashboard-api    없음 (Pod Identity)

== 4/5 Pod Identity
됨    연결 iot/sensor-worker         iot-step4-sensor-worker-role
됨    연결 iot/dashboard-api         iot-step4-dashboard-api-role
됨    연결 iot/verify                없음 (AWS를 부르지 않는다)
됨    연결 iot/web                   없음 (AWS를 부르지 않는다)

== 5/5 metrics-server (확인만, 4.7에서 다룬다)
없음 metrics-server                  kubectl top · HPA가 아직 안 된다 → 4.7

4.2 확인 통과
```

| 보이는 것 | 뜻 |
| --- | --- |
| `pvc/verify-results ebs Pending` | 정상 (4.3에서 verify Job이 돌면 `Bound`) |
| `키 Secret ... 없음` | step3 방식의 키가 EKS에 들어가 있지 않다 |
| `metrics-server 없음` | EKS Auto Mode에는 metrics-server가 **기본으로 없다** (step3에서는 3.10에서 직접 설치). `kubectl top`과 HPA에 필요하므로 4.7에서 넣는다 |

---

## 8. 콘솔에서 보기

다음 화면을 열어 본다 (그림을 남긴다, 계정 ID는 가린다).

| 화면 | 볼 것 |
| --- | --- |
| EKS > Clusters > `iot-eks` > **Networking(네트워크)** | Gateway API CRD 관리 **Managed(관리형)** |
| EKS > `iot-eks` > **Access > Pod Identity associations** | `iot` / `sensor-worker` → `iot-step4-sensor-worker-role`, `iot` / `dashboard-api` → `iot-step4-dashboard-api-role` |
| IAM > Roles > `iot-step4-sensor-worker-role` > **Trust relationships** | Principal **`pods.eks.amazonaws.com`**, Action **`sts:AssumeRole` · `sts:TagSession`** |
| IAM > Roles > `iot-step4-sensor-worker-role` > **Permissions** | 인라인 정책 **`iot-step4-sensor-worker`** (Customer inline) |
| EKS > `iot-eks` > **Access > Pod Identity 연결** 위 안내 | "Amazon EKS Pod Identity 에이전트는 이미 EKS 자율 모드 컴퓨팅에 포함되어 있습니다" → 추가 기능(add-on)을 설치하지 않는다 |
| EKS > `iot-eks` > Resources > Storage > StorageClasses | `ebs` · `gp2` (2개, 2장 설명) |
| EKS > `iot-eks` > Resources > **Extensions > CustomResourceDefinitions** | `gatewayclasses.gateway.networking.k8s.io` 등 Gateway API CRD 12개 |

> **GatewayClass `eks` 자체는 콘솔 Resources에서 찾을 수 없다** (실제 확인: 검색해도 안 나옴). 콘솔은 표준 Kubernetes 리소스와 CRD **목록**만 보여 주고, CRD로 만든 리소스(GatewayClass · Gateway · HTTPRoute …)는 보여 주지 않는다. GatewayClass는 kubectl로 본다:
>
> `kubectl --context iot-eks get gatewayclass eks` → `eks  eks.amazonaws.com/gateway-alb  True` (3장 4/4와 같다)

---

## 9. step3에서 직접 한 것 ↔ EKS

| 영역 | step3 (EC2 · kubeadm, 직접) | EKS Auto Mode (4.2) | 장 |
| --- | --- | --- | --- |
| 스토리지 드라이버 | local-path-provisioner **설치** (`infra/step3/node/local-path-storage.yaml`, 3.7) | EBS 기능 **내장** (`ebs.csi.eks.amazonaws.com`) | 2장 |
| StorageClass | `local-path` (설치하면 같이 생김) | `ebs` **직접 만든다** (Auto Mode는 만들어 주지 않는다) | 2장 |
| 볼륨 위치 | 노드 디스크 폴더 → **그 노드에 묶임**, 크기 제한 없음 | EBS gp3 · 암호화 → **그 가용 영역에 묶임**, 1Gi | 2 · 4장 |
| Gateway API CRD | Envoy Gateway chart가 넣음 (버전도 직접 관리) | **AWS가 설치 · 관리** (관리형) | 3장 |
| 입구 컨트롤러 | Envoy Gateway **설치** (`envoy-gateway-values.yaml`), GatewayClass `eg` | ALB 컨트롤러 **내장**, GatewayClass `eks` | 3장 |
| 입구 | Envoy 프록시 Pod + NodePort 30080 + 보안 그룹 내 IP만 | **ALB** (4.3에서 생김) | 4.3 |
| AWS 자격 증명 | IAM **사용자 키** 2개 → Secret `aws-<앱>` → envFrom | **Pod Identity** 역할 2개 + 연결. 키 없음 | 5 · 6장 |
| chart 밖 설정 | `create-secrets.sh` (`ssh cp`): Secret 3개 + ConfigMap | `create-app-config.sh` (WSL `--context iot-eks`): Secret 1개 + ConfigMap + PVC | 4장 |
| metrics-server | 직접 설치 (3.10) | 없음 → 4.7 | 7장 |

---

## 10. 요금

4.2에서 만드는 것은 **대부분 요금이 없다**.

| 자원 | 요금 | 4.2 끝 상태 |
| --- | --- | --- |
| StorageClass · GatewayClass · namespace · Secret · ConfigMap | 없음 | 있음 |
| PVC `verify-results` | **Pending이라 EBS가 아직 없다** → 없음 | 4.3에서 EBS gp3 1Gi (월 약 $0.1) |
| IAM 역할 · Pod Identity 연결 | 없음 | 있음 |
| 6장 테스트 Pod | Pod가 돌 동안 노드 1대 (몇 분) | 지운 뒤 몇 분 안에 노드가 줄어든다 |
| ALB | 4.2에서는 만들지 않는다 | 4.3 |

`bash infra/step4/eks/status.sh`로 확인하면 4.1 끝과 같다 — **노드 0대(테스트 뒤 몇 분), EBS(PV) 0개, NAT 2개, 로드밸런서 0개, 탄력적 IP 2개**. 시간당 약 $0.23 (4.1 8장)은 그대로다.

---

## 11. 문제 해결

| 증상 | 원인 | 해결 |
| --- | --- | --- |
| 2장 `기본 클래스가 'ebs gp2' 이다` 처럼 둘 이상 | 다른 StorageClass에도 기본 표시가 있다 | `kubectl --context iot-eks annotate storageclass <다른 이름> storageclass.kubernetes.io/is-default-class-` 후 다시 실행 |
| 2장 `StorageClass ... is invalid: parameters: Forbidden` | 이미 있는 `ebs`를 다른 값으로 바꾸려 했다 (StorageClass는 고칠 수 없다) | `kubectl --context iot-eks delete storageclass ebs` 후 다시 (이 클래스를 쓰는 PVC가 없을 때만) |
| 3장 1/4 `InvalidParameterException` (compute · storage도 같이 적으라는 메시지) | 설정을 바꿀 때 Auto Mode 3가지를 함께 보내야 하는 경우 | 아래 **"3가지를 함께 보내는 명령"** 실행 후 `setup-gateway.sh` 다시 |
| 3장 1/4 `ResourceInUseException` | 다른 클러스터 변경이 진행 중 | 몇 분 뒤 다시 실행 (`aws eks list-updates --name iot-eks`) |
| 3장 1/4 `Unknown parameter ... gatewayApi` | aws CLI가 오래되어 이 옵션을 모른다 | 4.1 9장의 aws CLI 업데이트 명령 → 다시 실행. 또는 아래 **콘솔 절차** |
| 3장 1/4 오류 · `Failed` (CRD 버전) | 클러스터에 v1보다 낮은 Gateway API CRD가 이미 있다 (관리형으로 바꾸는 요청이 거부된다) | `kubectl --context iot-eks get crd \| grep gateway` 로 확인. 4.1에서 만든 새 클러스터라면 없어야 한다 |
| 3장 2/4 `Gateway API CRD가 없다` | 설정 반영이 늦다 | 2 ~ 3분 뒤 `setup-gateway.sh` 다시 (1/4는 `있음`으로 넘어간다) |
| 3장 2/4 `gateway.k8s.aws 가 없다` | AWS 확장 CRD가 아직 안 들어왔다 | 몇 분 뒤 다시. 계속 없으면 4.3 전에 `kubectl --context iot-eks get crd` 결과를 남겨 둔다 |
| 3장 3/4 `timed out waiting for the condition` | GatewayClass가 Accepted가 안 됨 | `kubectl --context iot-eks describe gatewayclass eks` 의 Conditions · Message 확인. controllerName이 `eks.amazonaws.com/gateway-alb`인지 |
| 4장 `.iot-step3/... 가 없다` | step3 값 폴더가 없다 (다른 PC 등) | step3.5 `bash infra/step3/aws/create-resources.sh` (있는 자원은 그대로 쓰고 폴더를 다시 만든다) |
| 4장 `주의 secret/aws-... 가 있다` | step3 방식 키 Secret이 EKS에 들어가 있다 | `kubectl --context iot-eks delete secret -n iot aws-sensor-worker aws-dashboard-api` (키가 Pod Identity보다 먼저 쓰인다) |
| 5장 `AccessDenied ... iam:PassRole` | 내 IAM 사용자에게 역할 전달 권한이 없다 | 관리자 권한 사용자로 실행 |
| 5장 `연결을 만들지 못했다` | 방금 만든 역할이 아직 퍼지지 않았다 · 신뢰 정책 문제 | 1분 뒤 다시. IAM > Roles > 역할 > Trust relationships가 `pods.eks.amazonaws.com`인지 |
| 6장 `kubectl wait ... timed out` | 노드 생성 · 이미지 받기가 늦다 | `kubectl --context iot-eks get pods -n iot -l iot.step4/test=pod-identity` · `describe pod` 의 Events. 다시 실행해도 된다 |
| 6장 `이상 나는 누구 ... Unable to locate credentials` (연결된 Pod) | 3/5에 `AWS_CONTAINER_...`가 없다 = 연결 이름이 Pod의 namespace · SA와 다르다 | `aws eks list-pod-identity-associations --cluster-name iot-eks` 의 namespace · SA 확인 → `create-pod-identity.sh` 다시 |
| 6장 `이상` 허용 호출 `AccessDenied` | 정책의 리전 · 계정 · 자원 이름이 다르다 | IAM > 역할 > 인라인 정책의 ARN 확인 (`ap-northeast-2` · 내 계정) |
| 6장 `이상` 허용 호출 `QueueDoesNotExist` · `ResourceNotFoundException` | step3 AWS 자원(SQS · DynamoDB)이 없다 | 0장 step3 AWS 자원 확인 → 없으면 step3.5 `create-resources.sh` |
| 6장 `이상 sqs get-queue-url ... NonExistentQueue` | 고치기 전 스크립트 (11/24 전에 받은 레포) | `git pull` 후 다시. 거부가 맞다 (6장 설명) |
| 7장 · 콘솔에서 GatewayClass가 안 보인다 | 콘솔은 CRD로 만든 리소스를 보여 주지 않는다 | `kubectl --context iot-eks get gatewayclass eks` (8장) |
| 6장 `이상` 거부여야 할 호출이 성공 | 역할에 다른 정책이 더 붙어 있다 | IAM > 역할 > Permissions에 인라인 정책 하나만 있는지 |
| 7장 `안 됨` 줄 | 해당 장을 실행하지 않았거나 실패 | 줄 이름에 맞는 장의 스크립트를 다시 실행 (여러 번 실행해도 된다) |

**3가지를 함께 보내는 명령** (3장 1/4의 `InvalidParameterException` 때만). 4.1과 같은 값에 Gateway API만 더한다:

```bash
NODE_ROLE_ARN=$(aws iam get-role --role-name iot-step4-eks-node-role --query Role.Arn --output text)
aws eks update-cluster-config --name iot-eks \
  --compute-config "{\"enabled\":true,\"nodeRoleArn\":\"$NODE_ROLE_ARN\",\"nodePools\":[\"general-purpose\",\"system\"]}" \
  --kubernetes-network-config '{"elasticLoadBalancing":{"enabled":true,"gatewayApi":{"crds":{"managed":true}}}}' \
  --storage-config '{"blockStorage":{"enabled":true}}'
```

**콘솔 절차** (CLI가 안 될 때, 강의와 같은 방법):

1. EKS 콘솔 > Clusters > `iot-eks` > **Networking(네트워크)** 탭
2. **Manage(관리)** > **Gateway API CRD 관리**에서 **Managed(관리형)** 선택 > **Save(저장)**
3. 클러스터 Status가 **Updating → Active**가 되면 `bash infra/step4/eks/setup-gateway.sh` 실행 (1/4는 `있음`으로 넘어가고 2/4부터 한다)

> **지우기**는 4.9에서 한다. 4.2 것만 되돌려야 하면: `kubectl --context iot-eks delete gatewayclass eks` · `kubectl --context iot-eks delete storageclass ebs` · `aws eks delete-pod-identity-association --cluster-name iot-eks --association-id <ID>` · IAM 역할 삭제(인라인 정책도 같이 지워진다).

---

## 12. 결과 요약

| 확인 | 결과 | 장 |
| --- | --- | --- |
| StorageClass | `ebs` = **기본 클래스**, gp3 · 암호화 · WaitForFirstConsumer | 2장 |
| Gateway API | CRD 관리 = **관리형** (CLI), CRD 표준 9 · AWS 확장 3 | 3장 |
| GatewayClass | `eks` → `eks.amazonaws.com/gateway-alb` **Accepted=True** | 3장 |
| namespace · chart 밖 설정 | `iot`, Secret `iot-device-cert`, ConfigMap `iot-aws`, PVC `verify-results`(ebs, Pending). 키 Secret **없음** | 4장 |
| Pod Identity | 역할 2개(step3 정책 그대로) + 연결 `iot/sensor-worker` · `iot/dashboard-api`. verify · web 연결 없음 | 5장 |
| Pod Identity 확인 | 연결된 SA: **assumed-role**, 허용 성공 · 허용 안 된 호출 **거부**. 연결 없는 SA: **자격 증명 없음** | 6장 |
| metrics-server | 확인만 (없으면 4.7) | 7장 |

### 상태 (시작 → 끝)

| 항목 | 시작 (4.1 끝) | 끝 (4.2) |
| --- | --- | --- |
| StorageClass | 없음 | **`ebs` (기본)** |
| Gateway API | CRD 관리 **비관리형** (4.1 콘솔), CRD · GatewayClass 없음 | **관리형 CRD + GatewayClass `eks`** |
| namespace `iot` | 없음 | **있음** (Secret 1 · ConfigMap 1 · PVC 1) |
| AWS 자격 증명 | 없음 (step3는 IAM 사용자 키) | **Pod Identity 역할 2개 + 연결 2개** |
| 앱 · ALB · EBS | 없음 | 없음 (4.3) |
| EKS | `iot-eks` ACTIVE (켜 둠) | 그대로 |
| EC2 개발 클러스터 | 정지 | 정지 (그대로) |

### 실제 실행 결과 (11/24)

| 항목 | 결과 |
| --- | --- |
| 실행 날짜 | 2026-11-24 (KST 11 ~ 12시) |
| 2장 StorageClass 목록 | **`ebs (default)`** + EKS가 넣어 둔 `gp2`(기본 아님) → 기본 클래스 `ebs` 하나 |
| 3장 설정 변경 걸린 시간 · CRD 개수 | **2분 34초** (Successful), CRD 표준 **9** · AWS 확장 **3** |
| 3장 GatewayClass Accepted까지 시간 | **3초** (`eks` → `eks.amazonaws.com/gateway-alb` True), 전체 2분 41초 |
| 4장 PVC 상태 | `verify-results` **Pending** · `ebs` (정상) |
| 5장 연결 ID | `iot/sensor-worker` a-a5xty6owxolt1sutm, `iot/dashboard-api` a-gub6ibjvtillauvcq |
| 6장 EKS가 넣은 환경 변수 전체 | `AWS_CONTAINER_CREDENTIALS_FULL_URI` · `AWS_CONTAINER_AUTHORIZATION_TOKEN_FILE` + 볼륨 `eks-pod-identity-token` |
| 6장 역할 세션 이름 형식 | `eks-iot-eks-<Pod 이름 앞부분>-<UUID>` |
| 6장 허용 · 거부 | 허용 2 성공, 거부: Scan → **AccessDenied**, SQS → **NonExistentQueue**(SQS의 거부 응답) |
| 6장 연결 없는 Pod 오류 · 걸린 시간 | **Unable to locate credentials**, 5초 |
| 7장 metrics-server 있음/없음 | **없음** → 4.7 |
| 8장 콘솔 | 네트워킹 Gateway API CRD 관리 **관리형**, Pod Identity 연결 2개, 역할 신뢰 관계 `pods.eks.amazonaws.com` · 인라인 정책 1개, StorageClass 2개. GatewayClass는 콘솔에 없음(kubectl로 확인) |

다음 단계: **4.3 배포와 ALB 노출** — chart(`values-eks.yaml`)에 Gateway · HTTPRoute(ALB)를 넣고 `helm upgrade`로 EKS에 앱을 올린다. verify Job이 돌면 PVC `verify-results`가 `Bound`가 된다.
