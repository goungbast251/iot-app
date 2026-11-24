# step4.3 배포와 ALB 노출

EC2에서 검증한 **같은 chart · 같은 이미지**를 EKS `iot-eks`에 `values-eks.yaml`로 배포하고, 입구를 Envoy Gateway(NodePort 30080)에서 **ALB**로 바꾼다. ALB는 Auto Mode 내장 Gateway API가 만든다 (4.2에서 켠 GatewayClass `eks`). 허용 IP는 **내 IP + NAT 2개**만 열고, 마지막으로 verify Job을 **ALB 주소로** 돌려 **16/16**을 확인한다.

| 이번에 하는 것 | 결과 |
| --- | --- |
| chart 수정 (iot-manifests) | `gateway.provider: alb` → LoadBalancerConfiguration · TargetGroupConfiguration 2개 · Gateway · HTTPRoute. **EC2 렌더링은 그대로** |
| `deploy.sh` | 사전 확인 → 허용 IP 3개 → `helm upgrade --install` → release `iot` **deployed**, Deployment 3개 **2/2** |
| `alb-check.sh` | Gateway **Programmed**, ALB **internet-facing**, 대상 그룹 2개 **healthy**, WSL → ALB `/` · `/api/thresholds` **200** |
| 브라우저 | `http://<ALB 주소>` 에서 대시보드 |
| `verify-eks.sh` | verify Job이 **ALB 주소로** TC-01 ~ 16 → **16개 중 16개 통과**, PVC `verify-results` **Bound**(EBS) |

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. 명령은 **모두 WSL**에서, **레포 맨 위(`~/iot-cloud/iot-app`)**에서 실행한다.
- 상자마다 **"이렇게 보이면 성공"** 출력이 있다. 다르면 10. 문제 해결에서 같은 증상을 찾는다.
- **이번 단계부터 ALB와 노드(2대 안팎)에 시간당 요금이 나간다** → 9장. **EC2 개발 클러스터는 정지 상태로 둔다** (`deploy.sh`가 켜져 있으면 멈춘다).

> **이 문서의 출력은 실제 결과다** (2026-11-24). 첫 verify는 `/healthz`가 ALB에서 web으로 가서 실패했다 → chart에 규칙 하나를 더하고 다시 실행했다 (2장 · 6장). 6장 · 9장은 다시 실행한 결과다.<br />
> 계정 ID(`111122223333`) · ALB 이름 · IP · 노드 이름 · 시각은 내 화면과 다르다. **굵은 글자**가 같으면 성공이다.<br />
> 화면 그림을 노션에 올릴 때 **계정 ID는 가린다.** 내 공인 IP도 가린다 (ALB 허용 IP).

---

## 목차

- 0장 시작 전에
- 1장 만드는 것
- 2장 chart에서 바뀐 것 (iot-manifests)
- 3장 배포 (`deploy.sh`)
- 4장 ALB 확인 (`alb-check.sh`)
- 5장 브라우저와 콘솔에서 보기
- 6장 verify 16/16 (`verify-eks.sh`)
- 7장 step3에서 바꾼 값과 이유
- 8장 앞으로 배포하는 방법
- 9장 요금
- 10장 문제 해결
- 11장 결과 요약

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
| 최신 코드 | `ls infra/step4/eks` | 4.2 파일 + **`alb-check.sh  deploy.sh  verify-eks.sh`** |
| 최신 chart | `git -C ../iot-manifests log --oneline -1` | **`step4.3: ALB에서 /healthz → dashboard-api`** 커밋 (`be6430e`) |
| 4.2 설정 | `bash infra/step4/eks/check-cluster.sh \| tail -n 1` | **`4.2 확인 통과`** |
| EC2 개발 클러스터 | `aws ec2 describe-instances --filters Name=tag:Project,Values=step3 --query 'Reservations[].Instances[].State.Name' --output text` | **`stopped stopped stopped`** (켜져 있으면 `bash infra/step3/stop-step.sh`) |
| helm | `helm version --short` | **`v4.3.1`** (4.1에서 설치) |
| WSL simulator | `pgrep -f 'python -m sim' \|\| echo 꺼짐` | **`꺼짐`** (켜져 있어도 `verify-eks.sh`가 끈다) |

> EC2 클러스터와 EKS는 같은 SQS · DynamoDB · SNS를 쓴다. 이번 단계부터 **EKS에서 앱이 돈다** → EC2는 계속 정지 상태로 둔다. 두 곳에서 sensor-worker가 같이 돌면 큐 메시지를 나눠 가져가 verify 결과가 틀린다.

---

## 1. 만드는 것

```txt
 WSL (내 IP) ──┐                                     공용 서브넷 2a · 2b
               ├── http:80 ──▶ ALB (internet-facing) ─┬─ /api ──▶ 대상 그룹 dashboard-api (Pod IP:8000, 상태 확인 /healthz)
 NAT 2개 ─────┘   허용 IP 3개만                        └─ /    ──▶ 대상 그룹 web           (Pod IP:8080, 상태 확인 /)
 (verify Job이 클러스터 안에서 나갈 때)                                     │
                                                       사설 서브넷 · Auto Mode 노드 (2대 안팎)
                                                         dashboard-api ×2 · web ×2 · sensor-worker ×2  ◀─ Pod Identity (4.2)
                                                         verify Job (실행할 때만) ── PVC verify-results (EBS gp3, 4.2)

 helm release iot (namespace iot, -f values-eks.yaml)
   Deployment 3 · Service 3 · SA 4 · PDB 3 · ConfigMap 2 · Gateway iot-gw · HTTPRoute iot
   LoadBalancerConfiguration iot-lb · TargetGroupConfiguration dashboard-api · web     ← 4.3에서 chart에 더한 것
 chart 밖 (4.2): StorageClass ebs · GatewayClass eks · Secret iot-device-cert · ConfigMap iot-aws · PVC verify-results
```

| 자원 | 만드는 곳 | 요금 |
| --- | --- | --- |
| 앱 Pod 6개 | `deploy.sh` (helm) | Pod에 맞춰 Auto Mode가 만든 **노드 시간당** |
| ALB · 대상 그룹 2개 · ALB 보안 그룹 | Gateway를 보고 Auto Mode가 | **ALB 시간당 + 사용량(LCU)** |
| EBS gp3 1Gi | verify Job이 처음 돌 때 (PVC `verify-results`) | **용량당** (월 약 \$0.1) |

| 정한 값 | 이유 |
| --- | --- |
| Gateway를 **chart 안에** (`gateway.provider: envoy \| alb`) | Gateway · HTTPRoute는 EC2와 같다. 입구를 만드는 쪽(EnvoyProxy ↔ LoadBalancerConfiguration)만 바뀐다 → HTTPRoute를 두 벌 만들지 않는다. GatewayClass는 클러스터 단위라 chart 밖 (4.2) |
| `scheme: internet-facing` | 기본값은 `internal`(VPC 안에서만)이다. WSL에서 열려면 적어야 한다 |
| 허용 IP = **내 IP + NAT 2개** | step3에서 보안 그룹으로 내 IP만 연 것과 같은 원칙. verify Job은 클러스터 안에서 **NAT를 거쳐** ALB로 나가므로 NAT 탄력적 IP도 넣는다. 전체 공개는 4.8(HTTPS)에서 다시 정한다 |
| 허용 IP는 **Git에 넣지 않는다** | 내 IP는 바뀐다. `deploy.sh`가 그때그때 찾아 `--set-json`으로 넣는다. 비어 있으면 chart가 렌더링을 멈춘다 (실수로 전체 공개 방지) |
| 상태 확인 경로 dashboard-api **`/healthz`**, web **`/`** | ALB 기본 경로는 `/`인데 dashboard-api는 `/`에서 404다 → 지정하지 않으면 대상이 unhealthy. 강의 Gallery는 `/`가 200이라 이 설정이 없었다 |
| 대상 유형 **`ip`** | ALB가 Pod IP로 바로 보낸다 (NodePort를 거치지 않는다). step3의 NodePort 30080이 필요 없다 |
| verify는 **ALB 주소로** (`verify.apiUrl`) | "밖에서 들어오는 길"까지 16/16으로 확인한다. 값이 비면 지금처럼 클러스터 안 주소 (EC2는 그대로) |
| 배포는 **WSL helm** (`--kube-context iot-eks`) | EKS API는 WSL에서 IAM 인증으로 바로 붙는다 (cp에 chart를 복사하지 않는다) |
| 무중단(ALB를 거친 롤링 중 실패 0) 확인은 **4.6** | 4.3은 배포 · 노출 · 16/16까지 |

---

## 2. chart에서 바뀐 것 (iot-manifests)

iot-manifests 커밋 **`0e6c60a` step4.3: EKS 입구 ALB** · **`be6430e` ALB에서 /healthz → dashboard-api** 에서 바뀐 파일:

| 파일 | 바뀐 것 |
| --- | --- |
| `templates/gateway.yaml` | `provider: envoy`(기본, EC2)면 지금과 같고, `alb`(EKS)면 EnvoyProxy 대신 **LoadBalancerConfiguration `iot-lb`** + **TargetGroupConfiguration 2개**. Gateway의 `parametersRef`가 그쪽을 가리킨다. `alb`일 때만 HTTPRoute 맨 앞에 **`/healthz` 정확히 일치 → dashboard-api** 규칙 (6장) |
| `templates/verify-job.yaml` | `DASHBOARD_API_URL` = `verify.apiUrl` (비면 `http://dashboard-api:8000`) |
| `values.yaml` | `gateway.provider: envoy`, `gateway.alb.*`(이름 · 체계 · 허용 IP 빈 목록 · 상태 확인 경로), `verify.apiUrl: ""` |
| `values-eks.yaml` | `gateway.enabled: true` · `provider: alb` · `className: eks` (4.0.5에서는 `enabled: false`) |
| `Chart.yaml` | `version: 0.3.1` (0.3.0 → `/healthz` 규칙) |

EKS 값으로 어떤 리소스가 나오는지 본다 (클러스터는 바꾸지 않는다):

```bash
helm template iot ../iot-manifests/charts/iot-app -n iot -f ../iot-manifests/charts/iot-app/values-eks.yaml \
  --set-json 'gateway.alb.sourceRanges=["192.0.2.1/32"]' | grep '^kind:' | sort | uniq -c
```

**이렇게 보이면 성공** — **`Gateway` 1 · `HTTPRoute` 1 · `LoadBalancerConfiguration` 1 · `TargetGroupConfiguration` 2**, `EnvoyProxy` 없음:

```txt
      2 kind: ConfigMap
      3 kind: Deployment
      1 kind: Gateway
      1 kind: HTTPRoute
      1 kind: LoadBalancerConfiguration
      3 kind: PodDisruptionBudget
      3 kind: Service
      4 kind: ServiceAccount
      2 kind: TargetGroupConfiguration
```

| 보이는 것 | 뜻 |
| --- | --- |
| `LoadBalancerConfiguration` | ALB 속성: `scheme: internet-facing`, `sourceRanges`(허용 IP). Gateway와 같은 namespace에 있어야 한다 |
| `TargetGroupConfiguration` 2 | Service `dashboard-api` · `web` 마다 대상 그룹 속성: `targetType: ip`, 상태 확인 경로 · `200` |
| `192.0.2.1/32` | 렌더링 확인용 **문서 예시 주소**. 실제 배포는 `deploy.sh`가 내 IP · NAT IP를 넣는다 |

허용 IP 없이 렌더링하면 **멈춘다** (실수로 전체 공개 방지):

```bash
helm template iot ../iot-manifests/charts/iot-app -n iot -f ../iot-manifests/charts/iot-app/values-eks.yaml > /dev/null
```

**이렇게 보이면 성공** — **`gateway.alb.sourceRanges가 비어 있다`**:

```txt
Error: execution error at (iot-app/templates/gateway.yaml:51:34): gateway.alb.sourceRanges가 비어 있다: 허용 IP 없이 인터넷에 열지 않는다 (EKS deploy.sh가 --set-json으로 넣는다)
```

ALB 쪽 렌더링 결과 (발췌):

```yaml
apiVersion: gateway.k8s.aws/v1
kind: LoadBalancerConfiguration
metadata:
  name: iot-lb
  namespace: iot
spec:
  scheme: internet-facing
  sourceRanges:
    - 192.0.2.1/32
---
apiVersion: gateway.k8s.aws/v1
kind: TargetGroupConfiguration
metadata:
  name: dashboard-api
  namespace: iot
spec:
  targetReference:
    name: dashboard-api
  defaultConfiguration:
    targetType: ip
    healthCheckConfig:
      healthCheckPath: /healthz
      healthCheckProtocol: HTTP
      matcher:
        httpCode: "200"
---
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: iot-gw
  namespace: iot
spec:
  gatewayClassName: eks
  infrastructure:
    parametersRef:
      group: gateway.k8s.aws
      kind: LoadBalancerConfiguration
      name: iot-lb
  listeners:
    - name: http
      protocol: HTTP
      port: 80
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: iot
  namespace: iot
spec:
  rules:
    - matches:                 # alb일 때만 (verify 시작 확인. EC2에는 없다)
        - path:
            type: Exact
            value: /healthz
      backendRefs:
        - name: dashboard-api
          port: 8000
    - matches:
        - path:
            type: PathPrefix
            value: /api
      backendRefs:
        - name: dashboard-api
          port: 8000
    - matches:
        - path:
            type: PathPrefix
            value: /
      backendRefs:
        - name: web
          port: 8080
```

> **EC2 렌더링은 한 글자도 바뀌지 않았다** (`helm template` 결과를 4.3 전과 비교해 차이 0줄). 새 설명은 렌더링에 나오지 않는 템플릿 주석(`{{/* */}}`)에만 적었고, `/healthz` 규칙도 `alb`일 때만 나온다. 그래서 4.0.5의 `check-chart.sh` 3/4(지금 release ↔ 새 chart 0줄)도 그대로 통과한다. `check-chart.sh`는 EKS 값 렌더링에 검사용 허용 IP를 넣도록 고쳤다.

---

## 3. 배포 (`deploy.sh`)

**3 ~ 10분** 걸린다 (노드가 생기고 Pod 6개가 Ready가 될 때까지).

```bash
bash infra/step4/eks/deploy.sh
```

**이렇게 보이면 성공** — 1/5 **`정지` · `ACTIVE` · `통과`**, 2/5 이미지 **`있음` 4개**, 3/5 허용 IP **3개**, 4/5 **`STATUS: deployed`**, 5/5 Deployment 3개 **`2  2`**:

```txt
== 1/5 사전 확인
정지      EC2 개발 클러스터 (step3)
ACTIVE    클러스터 iot-eks
통과      4.2 클러스터 기본 설정 (check-cluster.sh)

== 2/5 chart · 이미지
chart     iot-manifests@0e6c60a (-f values-eks.yaml)
있음      iot-sensor-worker:eeb9afa
있음      iot-dashboard-api:eeb9afa
있음      iot-web:eeb9afa
있음      iot-simulator:eeb9afa

== 3/5 ALB 허용 IP (내 IP + NAT 2개)
내 IP     203.0.113.10/32
NAT       15.165.x.x/32 · 43.200.x.x/32 (verify Job이 클러스터 안에서 ALB로 나갈 때 쓰는 주소)

== 4/5 helm upgrade --install iot (3 ~ 10분: 노드가 생기고 Pod가 Ready가 될 때까지)
Release "iot" does not exist. Installing it now.
NAME: iot
NAMESPACE: iot
STATUS: deployed
REVISION: 1
deployed  (1m35s)

== 5/5 결과
NAME            READY   WANT   IMAGE
dashboard-api   2       2      111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-dashboard-api:eeb9afa
sensor-worker   2       2      111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-sensor-worker:eeb9afa
web             2       2      111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-web:eeb9afa

POD                              STATUS    NODE                  IP
dashboard-api-8694d656df-5hv7r   Running   i-03fcfef98fe842b6d   10.0.207.82
dashboard-api-8694d656df-nshgs   Running   i-0e284c724d15592ed   10.0.255.160
sensor-worker-8f87666c7-4kbj9    Running   i-0e284c724d15592ed   10.0.255.162
sensor-worker-8f87666c7-kclwp    Running   i-03fcfef98fe842b6d   10.0.207.81
web-6976fd87d4-jl922             Running   i-03fcfef98fe842b6d   10.0.207.80
web-6976fd87d4-tr5gf             Running   i-0e284c724d15592ed   10.0.255.161

  i-03fcfef98fe842b6d    Ready   c5a.large    ap-northeast-2b   general-purpose
  i-0e284c724d15592ed    Ready   c5a.large    ap-northeast-2b   general-purpose

REVISION  UPDATED                   STATUS    CHART          APP VERSION  DESCRIPTION
1         Tue Nov 24 12:20:56 2026  deployed  iot-app-0.3.0  eeb9afa      iot-manifests@0e6c60a (eks)

ALB는 Gateway를 만든 뒤 Auto Mode가 따로 만든다 (2 ~ 5분) → bash infra/step4/eks/alb-check.sh
```

| 단계 | 하는 일 | 보이는 것의 뜻 |
| --- | --- | --- |
| 1/5 | EC2 인스턴스 `running` 0대, 클러스터 ACTIVE, `check-cluster.sh` 통과 | 큐를 나눠 먹지 않게, 4.2 설정(StorageClass · GatewayClass · Pod Identity · chart 밖 설정)이 있는지 |
| 2/5 | iot-manifests에 **커밋 안 한 변경이 없는지**, ECR 주소 · 태그 4개 | Git에 있는 chart만 배포한다 (4.0.5 규칙) |
| 3/5 | `checkip.amazonaws.com`으로 내 IP, VPC 스택 `iot-step4-vpc`의 탄력적 IP 2개 | ALB 보안 그룹에 들어갈 주소 |
| 4/5 | `helm upgrade --install iot ... --kube-context iot-eks -f values-eks.yaml --set-json gateway.alb.sourceRanges=[...] --reset-values --wait` | 처음이면 `Installing it now` (EKS에는 release가 없었다). `--wait`: Deployment가 모두 Ready가 될 때까지 기다린다 |
| 5/5 | Deployment · Pod · 노드 · helm history | Pod 6개가 Auto Mode가 만든 노드에 놓였다 |

> **두 번째 실행부터** (6장에서 chart를 고친 뒤 등): 4/5가 `Release "iot" has been upgraded`, **REVISION 2**가 된다. 이미지 · Pod 설정이 같으면 Pod는 다시 뜨지 않는다 (AGE가 그대로). 2/5의 `chart iot-manifests@...`는 지금 커밋이다 → 먼저 `git -C ../iot-manifests pull`.

> **실제로는 노드 2대가 모두 `ap-northeast-2b`** 였다. 분산 규칙이 노드(hostname) 기준이라 정상이다. 가용 영역 분산은 4.6.

> **노드가 2대 이상 생기는 이유**: chart의 분산 규칙(3.10, `topologyKey: kubernetes.io/hostname`, `DoNotSchedule`)이 같은 앱 Pod 2개를 **다른 노드**에 두게 한다 → Auto Mode가 노드를 2대 이상 만든다. step3에서는 노드 3대가 이미 있었다. 가용 영역까지 나누는 것은 4.6에서 다룬다.

> Pod가 뜰 때 **init container `check-dynamodb`**(DynamoDB `iot_thresholds` 읽기)가 먼저 돈다. EKS에서는 키 Secret 없이 **Pod Identity**로 읽는다 → 여기서 통과하면 4.2의 연결이 실제 앱 Pod에도 붙은 것이다.

---

## 4. ALB 확인 (`alb-check.sh`)

Gateway를 보고 Auto Mode가 ALB를 만든다. 대상이 healthy가 되고 DNS 이름이 퍼지기까지 **3 ~ 7분** 걸린다. 스크립트가 기다린다.

```bash
bash infra/step4/eks/alb-check.sh
```

**이렇게 보이면 성공** — 1/4 **`PROGRAMMED True`**, 2/4 **`Accepted=True ResolvedRefs=True`**, 3/4 **`internet-facing`** · 허용 IP **3개** · 대상 4개 모두 **`healthy`**, 4/4 **`200`** 두 줄 · `total 6`:

```txt
== 1/4 Gateway iot-gw (ALB 생성 2 ~ 5분)
NAME     CLASS   ADDRESS                                                                PROGRAMMED   AGE
iot-gw   eks     k8s-iot-iotgw-53a56e6d48-1262713597.ap-northeast-2.elb.amazonaws.com   True         4m11s
Programmed (1m44s)  주소 k8s-iot-iotgw-53a56e6d48-1262713597.ap-northeast-2.elb.amazonaws.com

== 2/4 HTTPRoute iot
  ResolvedRefs=True Accepted=True

== 3/4 ALB · 대상 그룹
  유형 application · 체계 internet-facing · 상태 active · 가용 영역 ap-northeast-2b,ap-northeast-2a
  80번 허용 IP: 15.165.x.x/32 203.0.113.10/32 43.200.x.x/32
  대상 그룹 2개 (모두 healthy가 될 때까지 최대 5분)
  앱             대상 그룹 이름               유형 상태확인  대상(Pod IP:포트:상태)
  web            k8s-iot-iot-2176713717       ip  /         10.0.207.80:8080:healthy 10.0.255.161:8080:healthy
  dashboard-api  k8s-iot-iot-5522a28d34       ip  /healthz  10.0.255.160:8000:healthy 10.0.207.82:8000:healthy

== 4/4 WSL → ALB (1m56s)
  /                200 text/html
  /api/thresholds  200 application/json
  /api/sensors     total 6 online 0 offline 6

브라우저: http://k8s-iot-iotgw-53a56e6d48-1262713597.ap-northeast-2.elb.amazonaws.com
```

> 첫 실행 화면(위 그림)은 스크립트를 고치기 전이라 3/4가 `이름 · 유형 · 포트(1) · 상태확인 · 대상` 칸이다. 위 출력은 고친 뒤 형식 (값은 같다).

| 보이는 것 | 뜻 |
| --- | --- |
| `PROGRAMMED True` · ADDRESS | Auto Mode가 ALB를 만들었다. ADDRESS = **ALB의 DNS 이름** (step3에서는 `노드 공인 IP:30080`) |
| `Accepted=True ResolvedRefs=True` | Gateway가 HTTPRoute를 받아들였고, `backendRefs`의 Service 2개를 찾았다 |
| `internet-facing` · 가용 영역 2개 | 공용 서브넷 2개(4.1 VPC의 `kubernetes.io/role/elb` 태그)에 ALB가 놓였다 |
| `80번 허용 IP` 3개 | Auto Mode가 만든 ALB 보안 그룹에 `sourceRanges`가 들어갔다. **`0.0.0.0/0`이 보이면 안 된다** |
| 대상 유형 `ip` · `:8000` / `:8080` | ALB → **Pod IP:컨테이너 포트**로 바로 (NodePort 없음). Auto Mode는 대상 그룹 자체의 포트를 자리 표시용 **`1`** 로 만들고 실제 포트는 대상마다 둔다 (콘솔 Port 칸이 1이어도 정상) |
| 대상 그룹 이름 `k8s-iot-iot-...` | 이름으로는 어느 앱인지 알 수 없다. 스크립트가 **상태 확인 경로**로 앱을 적는다 (`/healthz` = dashboard-api, `/` = web) |
| 줄 순서 (`ResolvedRefs` · `Accepted`, 허용 IP, 가용 영역) | AWS · Kubernetes가 주는 순서 그대로다. 순서는 달라도 된다 |
| 상태 확인 `/healthz` · `/` | TargetGroupConfiguration 값이 들어갔다 |
| 대상 `healthy` 2개씩 | replicas 2 = 대상 2. 새로 붙은 대상은 `initial` → `healthy`로 바뀐다 (스크립트가 기다린다) |
| `/api/sensors ... online 0 offline 6` | 정상. 지금 센서 데이터를 보내는 곳이 없다 (6장 verify가 보낸다) |

---

## 5. 브라우저와 콘솔에서 보기

브라우저(Windows)에서 4장 마지막 줄의 주소 `http://k8s-iot-iotgw-....elb.amazonaws.com` 을 연다.

| 화면 | 볼 것 |
| --- | --- |
| 대시보드 | step3(`노드 IP:30080`)와 **같은 화면**. 센서 6개 (6장 verify 전에는 `offline`이어도 정상) |
| 주소창 | `http://` (HTTPS는 4.8) |

콘솔 (그림을 남긴다, 계정 ID · 내 IP는 가린다):

| 화면 | 볼 것 |
| --- | --- |
| EC2 > Load Balancers > `k8s-iot-iotgw-...` | Type **application**, Scheme **Internet-facing**, DNS name = Gateway ADDRESS, 가용 영역 2개 |
| 같은 ALB > Listeners and rules | **HTTP:80**, 규칙: `/healthz` · `/api` → dashboard-api 대상 그룹, 나머지 → web 대상 그룹 (HTTPRoute 그대로) |
| EC2 > Target Groups > `k8s-iot-iot-...` (Health checks 탭 경로가 **`/healthz`** 인 것) > Targets | 대상 2개 **Healthy**, Port **8000** |
| 같은 ALB > Security | 인바운드 80 = **허용 IP 3개만** |
| EKS > `iot-eks` > Resources > Workloads | Deployment 3개 · Pod 6개 |

---

## 6. verify 16/16 (`verify-eks.sh`)

EC2와 같은 verify Job(TC-01 ~ 16)을 **ALB 주소로** 돌린다. Pod는 클러스터 안에 있지만 `DASHBOARD_API_URL`이 ALB라서 **NAT → ALB → dashboard-api** 길로 부른다. **10 ~ 15분** 걸린다.

```bash
bash infra/step4/eks/verify-eks.sh
```

**이렇게 보이면 성공** — 2/4 **`DASHBOARD_API_URL=http://k8s-iot-iotgw-...`**, 3/4 **`결과: 16개 중 16개 통과`** · **`Complete`**, 4/4 PVC **`Bound`** · **`ebs`**:

```txt
== 1/4 준비
ALB       http://k8s-iot-iotgw-53a56e6d48-1262713597.ap-northeast-2.elb.amazonaws.com (/api/thresholds 200)
꺼짐      WSL simulator

== 2/4 verify Job 만들기 (DASHBOARD_API_URL = ALB)
만듦      job.batch/verify-gxlxq
  DASHBOARD_API_URL=http://k8s-iot-iotgw-53a56e6d48-1262713597.ap-northeast-2.elb.amazonaws.com

== 3/4 결과 (노드 · EBS 준비 1 ~ 3분 + 검증 10분 안팎)
결과 파일: /results/verify-20261124T063958Z.log (노드 i-0e284c724d15592ed, uid 10001)
결과: 16개 중 16개 통과
NAME           STATUS
verify-gxlxq   Complete

== 4/4 결과 파일 PVC (ebs)
NAME             STATUS   VOLUME                                     CAPACITY   ACCESS MODES   STORAGECLASS   VOLUMEATTRIBUTESCLASS   AGE
verify-results   Bound    pvc-282eeeb7-9cde-4460-bebe-a388a78fe364   1Gi        RWO            ebs            <unset>                 3h50m
  EBS vol-0b7699bb0e6d49d14 · 1Gi · 가용 영역 ap-northeast-2b
POD                  NODE                  IMAGE
verify-gxlxq-8mh7x   i-0e284c724d15592ed   111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-simulator:eeb9afa
```

| 보이는 것 | 뜻 |
| --- | --- |
| `DASHBOARD_API_URL=http://k8s-iot-...` | `verify.apiUrl`이 들어갔다 (EC2는 `http://dashboard-api:8000`) |
| `16개 중 16개 통과` | MQTT(IoT Core) → IoT 규칙 → SQS → **EKS sensor-worker**(Pod Identity) → DynamoDB · SNS → **EKS dashboard-api** → **ALB** 전체 경로가 EC2와 같게 동작한다 |
| `uid 10001` | verify Job의 `fsGroup: 10001`로 EBS 볼륨에 쓸 수 있었다 (4.2 4장) |
| PVC `Bound` · `ebs` | 4.2에서 `Pending`이던 PVC가 **첫 verify Pod가 놓인 가용 영역**에 EBS로 만들어졌다 |
| `가용 영역 ap-northeast-2b` | 다음 verify Job도 **이 가용 영역의 노드**에만 놓인다 (EBS는 다른 AZ에 붙지 않는다 → 4.6) |

> **첫 실행은 실패했다** (`Failed`, 0초 만에 종료 코드 1). verify는 시작할 때 `/healthz`로 dashboard-api가 떴는지 본다. 그런데 HTTPRoute가 `/api`만 dashboard-api로 보내서 `/healthz`는 **web**으로 갔고, web이 대시보드 HTML(200)을 돌려줘 `JSONDecodeError`로 끝났다. EC2 verify는 클러스터 안 주소로 dashboard-api를 직접 불러서 드러나지 않았다 (입구를 거쳐 검증한 것은 이번이 처음). → chart `0.3.1`에 `/healthz` 정확히 일치 규칙을 더하고 **`deploy.sh` → `alb-check.sh` → `verify-eks.sh`** 를 다시 실행한다.<br />
> 이제 `verify-eks.sh`는 16/16이 아니면 **로그 마지막 30줄과 종료 코드**를 그대로 보여 준다 (그때는 결과 줄을 걸러 내서 Traceback이 안 보였다).

> 결과 줄이 `연결 실패`(종료 코드 2)면 Pod → ALB가 막힌 것이다. 대부분 **NAT IP가 허용 IP에 없을 때**다 → 10장.

브라우저를 새로 고침하면 verify가 보낸 센서 값 · 이상징후 · 알림이 보인다 (verify가 끝나고 60초가 지나면 센서는 다시 `offline`).

---

## 7. step3에서 바꾼 값과 이유

같은 chart · 같은 이미지에 **`values-eks.yaml`과 `deploy.sh`가 넣는 값만** 다르다.

| 항목 | EC2 (step3 · `values.yaml`) | EKS (`values-eks.yaml` · `deploy.sh`) | 이유 |
| --- | --- | --- | --- |
| 이미지 | ECR `iot-*:eeb9afa` | **같다** | EC2에서 검증한 이미지가 그대로 운영에 간다 (4.0.5) |
| AWS 자격 증명 | `aws.useSecret: true` (IAM 사용자 키 Secret) | `false` → **Pod Identity** | 4.2 |
| 입구 | `provider: envoy`, GatewayClass `eg`, EnvoyProxy Pod 2개 + NodePort 30080 | `provider: alb`, GatewayClass **`eks`**, **ALB** | Auto Mode 내장. 입구 Pod를 우리가 돌리지 않는다 |
| 접속 주소 | `http://<노드 공인 IP>:30080` (노드를 켤 때마다 바뀜) | `http://<ALB DNS 이름>` (Gateway를 지우기 전까지 그대로) | 도메인 연결은 4.8 |
| 허용 IP | 보안 그룹: 내 IP (3.0) | `sourceRanges`: **내 IP + NAT 2개** | verify Job이 NAT를 거쳐 ALB로 나간다 |
| 상태 확인 | Envoy가 Service 엔드포인트(= readiness Ready Pod)로 보낸다 | ALB 대상 그룹이 직접 확인: **`/healthz`** · `/` | ALB 기본 경로 `/`는 dashboard-api에서 404 |
| verify가 부르는 주소 | `http://dashboard-api:8000` (클러스터 안) | **`http://<ALB>`** (`verify.apiUrl`) | 바깥 입구까지 검증 |
| 결과 PVC | `local-path` (노드 폴더) | **`ebs`** (EBS gp3, 가용 영역에 묶임) | 4.2 |
| 배포하는 곳 | cp에서 helm (`ssh cp`, chart 복사) | **WSL helm** `--kube-context iot-eks` | EKS API에 IAM 인증으로 바로 |
| replicas · 롤링 · 분산(hostname) · PDB · 리소스 · probe | 3.9 ~ 3.10 값 | **같다** | 이미 검증한 값. Auto Mode가 분산에 맞춰 노드를 만든다. 가용 영역 분산은 4.6, 자동 확장은 4.7 |
| 노드 | EC2 3대 고정 (t3.medium) | Pod에 맞춰 **Auto Mode가 만든다** (2대 안팎) | 4.1 |

---

## 8. 앞으로 배포하는 방법

4.0.5의 흐름에 EKS가 붙는다. **지금 실행하지 않는다.**

| 할 일 | 어디서 |
| --- | --- |
| 1. 이미지 만들고 올리기 | `iot-app`: `bash infra/step4/ecr/push-images.sh` → 새 태그 |
| 2. 태그 바꾸기 (3곳) | `iot-manifests`: `values.yaml` `image.tag` · `verify.tag`, `Chart.yaml` `appVersion` → 커밋 · push |
| 3. 개발/테스트에서 확인 | EC2 켜기 → `check-chart.sh` → `helm-upgrade.sh` → `verify-job.sh` 16/16 → **EC2 끄기** |
| 4. 운영에 배포 | **`deploy.sh` → `alb-check.sh` → `verify-eks.sh` 16/16** |

> 내 IP가 바뀌면(다른 곳에서 접속 · 공유기 재시작) ALB에 못 들어온다 → `deploy.sh`를 다시 실행하면 허용 IP만 바뀐다 (REVISION이 하나 올라간다, Pod는 다시 뜨지 않는다).

---

## 9. 요금

| 자원 | 요금 (서울, 대략) | 4.3 끝 상태 |
| --- | --- | --- |
| EKS · NAT 2 · 공인 IPv4 2 | 시간당 약 \$0.23 (4.1 8장) | 계속 |
| **노드** | 인스턴스 요금 + Auto Mode 관리 요금 (c5a.large 2대면 시간당 약 \$0.2) | **2대 안팎 (계속)** |
| **ALB** | 시간당 약 \$0.0225 + 사용량(LCU) | **1개 (계속)** |
| EBS gp3 1Gi | 월 약 \$0.1 | 1개 |
| **합계** | **시간당 약 \$0.45, 하루 약 \$11** | 4.9에서 청구서로 확인 |

```bash
bash infra/step4/eks/status.sh
```

**이렇게 보이면 성공** — 노드 **2대 안팎**, EBS(PV) **1개**, NAT **2개**, 로드밸런서 **1개 `application`**:

```txt
== 클러스터
iot-eks                ACTIVE	1.36
iot-step4-vpc          vpc-04db11a86aedfc887

== 시간당 요금이 나가는 자원
노드 (EC2)             2대  c5a.large c5a.large
EBS (PV)               1개
NAT 게이트웨이         2개
로드밸런서             1개 application:k8s-iot-iotgw-53a56e6d48
탄력적 IP (NAT)        2개
```

> 금액은 대략값이다. 노드 유형 · 수는 Auto Mode가 고른다 (내 화면과 다를 수 있다).

---

## 10. 문제 해결

| 증상 | 원인 | 해결 |
| --- | --- | --- |
| 3장 1/5 `EC2 개발 클러스터가 켜져 있다` | step3 인스턴스가 running | `bash infra/step3/stop-step.sh` 후 다시 |
| 3장 1/5 `4.2 설정이 덜 됐다` | 4.2 스크립트 일부를 안 했다 | `bash infra/step4/eks/check-cluster.sh` 의 `안 됨` 줄 → 4.2 runbook 해당 장 |
| 3장 2/5 `커밋하지 않은 변경이 있다` | iot-manifests에서 고친 채로 | `git -C ../iot-manifests status` → 커밋 · push 하거나 되돌린다 |
| 3장 3/5 `내 공인 IP를 알 수 없다` | 밖으로 HTTPS가 안 나간다 | `curl -s https://checkip.amazonaws.com` 확인 (회사 · 학교 망이면 다른 망에서) |
| 3장 3/5 `NAT 탄력적 IP가 2개가 아니다` | VPC 스택 문제 | `aws ec2 describe-addresses --filters Name=tag:aws:cloudformation:stack-name,Values=iot-step4-vpc` |
| 3장 4/5 `timed out` · `release 상태가 failed` | Pod가 Ready가 안 됐다 | `kubectl --context iot-eks get pods -n iot` → 아래 줄들. 고친 뒤 `deploy.sh` 다시 (REVISION이 올라간다) |
| Pod `Pending` 오래 | 노드가 아직 없다 (1 ~ 3분 정상) | `kubectl --context iot-eks describe pod -n iot <Pod>` 의 Events, `kubectl --context iot-eks get nodeclaims` |
| Pod `Init:Error` · `Init:CrashLoopBackOff` | `check-dynamodb`가 DynamoDB를 못 읽는다 | `kubectl --context iot-eks logs -n iot <Pod> -c check-dynamodb`. `AccessDenied` · `Unable to locate credentials` → 4.2 6장 `pod-identity-test.sh` |
| sensor-worker `0/1 Running` (Ready 아님) | `/healthz`는 "최근 90초 안에 SQS를 받아 봤는가" → SQS 권한 · 연결 | `kubectl --context iot-eks logs -n iot deploy/sensor-worker`. 처음 1 ~ 2분은 정상 |
| `ImagePullBackOff` | ECR 태그 · 노드 역할 | 4.1 9장 같은 줄 |
| `gateway.alb.sourceRanges가 비어 있다` | helm을 손으로 실행했다 | `deploy.sh`로 배포한다 (허용 IP를 넣어 준다) |
| 4장 1/4 `timed out` (Programmed 안 됨) | ALB를 못 만든다 | `kubectl --context iot-eks describe gateway -n iot iot-gw` 의 Conditions · Events. `kubectl --context iot-eks get loadbalancerconfiguration -n iot` 가 있는지, 4.2 GatewayClass `eks` Accepted인지 |
| 4장 2/4 `ResolvedRefs` 가 False | Service 이름 · 포트가 다르다 | `kubectl --context iot-eks get svc -n iot` (`dashboard-api 8000`, `web 8080`) |
| 4장 3/4 대상이 `unhealthy` | 상태 확인 경로가 200이 아니다 | `aws elbv2 describe-target-health --target-group-arn <ARN> --query 'TargetHealthDescriptions[].TargetHealth'` 의 Reason. `Target.ResponseCodeMismatch` → 경로 확인 (dashboard-api `/healthz`) |
| 4장 3/4 대상 `unhealthy` · `Target.Timeout` | ALB → Pod 보안 그룹 | Auto Mode가 노드 보안 그룹에 ALB 규칙을 넣는다. 몇 분 뒤 다시. 계속이면 콘솔 Target Groups > Targets 의 상세 사유 |
| 4장 3/4 `⚠ 0.0.0.0/0 이 열려 있다` | 허용 IP 없이 만들어졌다 | `deploy.sh` 다시 → `alb-check.sh` |
| 4장 4/4 `000` | DNS가 아직 안 퍼졌다 · 내 IP가 허용 IP와 다르다 | 1 ~ 2분 뒤 다시. `curl -s https://checkip.amazonaws.com` 이 3/5의 내 IP와 다르면 `deploy.sh` 다시 |
| 4장 4/4 `503` | 대상이 아직 없다 · healthy가 아니다 | 3/4 대상 상태 확인 |
| 6장 1/4 `/api/thresholds 가 000` | 위 4장 4/4와 같다 | 위 줄 |
| 6장 `Failed` 즉시, 로그에 `JSONDecodeError` (`rig.get("/healthz")`) | ALB에서 `/healthz`가 web으로 갔다 (chart 0.3.0) | `git -C ../iot-manifests pull` (chart **0.3.1**) → `deploy.sh` → `alb-check.sh` → `verify-eks.sh`. 확인: `curl -s http://<ALB>/healthz` 가 JSON이어야 한다 (HTML이면 아직 0.3.0) |
| 6장 `연결 실패` · 종료 코드 2 | verify Pod → ALB가 막혔다 (NAT IP가 허용 IP에 없다) | `alb-check.sh` 3/4의 허용 IP에 NAT 2개가 있는지 → 없으면 `deploy.sh` 다시 |
| 6장 TC-01 ~ 05 `FAIL` | 메시지가 sensor-worker까지 안 온다 | EC2가 켜져 있지 않은지(큐를 나눠 먹는다), `kubectl --context iot-eks logs -n iot deploy/sensor-worker` |
| 6장 TC-07 ~ 11이 오래 걸린다 | 직전 알림 뒤 5분 생략 규칙 → verify가 스스로 기다린다 | 정상 |
| 6장 PVC가 계속 `Pending` | verify Pod가 아직 안 놓였다 · StorageClass | `kubectl --context iot-eks describe pvc -n iot verify-results` 의 Events |
| 6장 verify Pod `Pending` (`volume node affinity conflict`) | EBS가 있는 가용 영역에 노드가 없다 | 정상이면 Auto Mode가 그 가용 영역에 노드를 만든다 (몇 분). 4.6에서 다룬다 |

> **되돌리기** (4.3 것만): `helm uninstall iot -n iot --kube-context iot-eks` → Gateway가 지워지면 **Auto Mode가 ALB를 지운다** (강의와 같은 순서: Gateway 먼저). PVC · Secret · ConfigMap · namespace(4.2)는 chart 밖이라 남는다. 모두 지우기는 4.9.

---

## 11. 결과 요약

| 확인 | 결과 | 장 |
| --- | --- | --- |
| chart | `gateway.provider: alb` → LoadBalancerConfiguration · TargetGroupConfiguration 2 · Gateway · HTTPRoute(+ `/healthz`), **EC2 렌더링 그대로** | 2장 |
| 배포 | release `iot` **deployed** (`iot-manifests@... (eks)`), Deployment 3개 **2/2**, 노드 2대 안팎 | 3장 |
| ALB | Gateway **Programmed**, **internet-facing**, 허용 IP **3개만**, 대상 그룹 2개(ip) 대상 **healthy** | 4장 |
| 접속 | WSL · 브라우저 → `http://<ALB>` `/` · `/api/*` **200** | 4 · 5장 |
| verify | ALB 주소로 **16개 중 16개 통과**, PVC `verify-results` **Bound**(EBS) | 6장 |

### 상태 (시작 → 끝)

| 항목 | 시작 (4.2 끝) | 끝 (4.3) |
| --- | --- | --- |
| EKS 앱 | 없음 | **release `iot` REVISION 2** (Pod 6개, 2는 chart 0.3.1) |
| 입구 | GatewayClass `eks`만 | **ALB** `http://k8s-iot-iotgw-....elb.amazonaws.com` (허용 IP 3개) |
| 노드 | 0대 | **2대 안팎** |
| PVC `verify-results` | Pending | **Bound** (EBS 1Gi) |
| chart | 0.2.0 (`values-eks`: gateway 끔) | **0.3.1** (`values-eks`: ALB) |
| EC2 개발 클러스터 | 정지 | 정지 (그대로) |

### 실제 실행 결과 (실행 후 채움)

| 항목 | 결과 |
| --- | --- |
| 실행 날짜 | 2026-11-24 (첫 배포 12:20 KST, REVISION 1 · chart 0.3.0) |
| 3장 배포 걸린 시간 · 노드 수 · 인스턴스 유형 · 가용 영역 | **1m35s**, 노드 **2대**, `c5a.large` 2대, 둘 다 **ap-northeast-2b** |
| 3장 Pod 배치 (노드별) | 노드마다 dashboard-api · sensor-worker · web **1개씩** (분산 규칙대로) |
| 4장 Programmed까지 시간 · 대상 healthy까지 시간 | Programmed **1m44s**, 4/4 시작까지 **1m56s** (대상 4개 healthy) |
| 4장 ALB 가용 영역 · 허용 IP 줄 | `ap-northeast-2b,ap-northeast-2a`, 허용 IP **3개** (내 IP + NAT 2), `0.0.0.0/0` 없음. 대상 그룹 포트는 `1`(자리 표시), 대상 포트 8000 / 8080 |
| 4장 `/` · `/api/thresholds` 응답 | **200** `text/html` · **200** `application/json`, `/api/sensors` total 6 · offline 6 |
| 6장 verify 결과 · 걸린 시간 | 1차: **Failed** (0초, `/healthz` → web → `JSONDecodeError`) → chart 0.3.1. 2차(15:39 KST 시작): **16개 중 16개 통과** · `Complete`, ALB 주소로 |
| 6장 EBS 가용 영역 | **ap-northeast-2b** `vol-0b7699bb0e6d49d14` (1차 실행 때 생김). 2차 verify Pod도 2b 노드 `i-0e284c724d15592ed`에, 같은 볼륨 |
| 9장 시간당 자원 | 노드 **2대**(c5a.large), EBS **1개**, NAT **2개**, 로드밸런서 **1개**(application), 탄력적 IP **2개** → 시간당 약 \$0.45 |

다음 단계: **4.4 데이터 유지** — 앱 · verify Pod와 노드를 교체해도 데이터(DynamoDB · EBS PVC)가 유지되는지 확인하고, DynamoDB는 VPC 엔드포인트로 연결한다.
