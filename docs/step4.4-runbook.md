# step4.4 데이터 유지

사설 서브넷(노드)에서 DynamoDB로 가는 길을 NAT가 아닌 **게이트웨이 엔드포인트**로 바꾼다. 그 다음 **앱 Pod 6개와 노드를 모두 새것으로 바꿔도** 데이터가 그대로인지 전후 기록으로 비교한다. 데이터는 클러스터 밖 **DynamoDB**와 노드 밖 디스크 **EBS**(PVC `verify-results`)에 있다.

| 이번에 하는 것 | 결과 |
| --- | --- |
| `create-endpoints.sh` | DynamoDB 게이트웨이 엔드포인트 **1개**, 사설 경로 테이블 **2개**에 `pl-... → vpce-...` 줄. 정책: **`iot_*` 테이블만** |
| `endpoint-check.sh` | 같은 역할의 Pod 2개 중 이름이 `ep-deny-test`인 Pod만 **`explicit deny in a VPC endpoint policy`** → 요청이 엔드포인트를 지난다 |
| `data-check.sh save 전` | DynamoDB 4개 테이블 건수 · 지문, EBS 볼륨 ID, 결과 파일 목록을 기록 |
| `replace-test.sh pods` | Pod **6개 모두 새 이름** → 비교 **데이터 그대로** |
| `replace-test.sh node all` | 노드를 **하나씩 모두** 새 노드로 → 비교 **데이터 그대로** (EBS **같은 볼륨 ID**) |
| `verify-eks.sh` | 바뀐 Pod · 노드로 **16개 중 16개 통과**, PVC에 **이전 결과 파일이 남아 있고** 새 파일이 하나 더 |

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. 명령은 **모두 WSL**에서, **레포 맨 위(`~/iot-cloud/iot-app`)**에서 실행한다.
- 상자마다 **"이렇게 보이면 성공"** 출력이 있다. 다르면 10. 문제 해결에서 같은 증상을 찾는다.
- 엔드포인트는 **요금이 없다.** 노드 교체 중에는 잠깐 노드가 1대 더 생길 수 있다 → 9장. **EC2 개발 클러스터는 정지 상태 그대로.**

> **이 문서의 출력은 11/24 실제 실행 결과다** (화면 그림과 같다). 실행 뒤 스크립트 세 군데를 고쳤다: `data-check.sh` 결과 파일 Pod(4장), `create-endpoints.sh` 경로 표시(2장), `replace-test.sh` Pod 세기(5장). 출력은 고친 스크립트 기준이고, 다른 점은 각 장 표에 적었다.<br />
> 계정 ID(`111122223333`) · 엔드포인트 ID · IP · 노드 이름 · 지문 · 시각은 내 화면과 다르다. **굵은 글자**가 같으면 성공이다.<br />
> 화면 그림을 노션에 올릴 때 **계정 ID는 가린다** (3장 거부 메시지 · 엔드포인트 정책에 나온다).

---

## 목차

- 0장 시작 전에
- 1장 만드는 것
- 2장 DynamoDB 엔드포인트 (`create-endpoints.sh`)
- 3장 엔드포인트를 지나는지 (`endpoint-check.sh`)
- 4장 지금 데이터 기록 (`data-check.sh save`)
- 5장 앱 Pod 바꾸기 (`replace-test.sh pods`)
- 6장 노드 바꾸기 (`replace-test.sh node all`)
- 7장 verify 16/16과 결과 파일
- 8장 step3과 비교
- 9장 요금
- 10장 문제 해결
- 11장 결과 요약

---

## 0. 시작 전에

```bash
cd ~/iot-cloud/iot-app
git pull
ls infra/step4/eks
```

| 항목 | 확인 (WSL) | 이렇게 나오면 됨 |
| --- | --- | --- |
| 최신 코드 | `ls infra/step4/eks` | 4.3 파일과 **`create-endpoints.sh  data-check.sh  dynamodb-endpoint-policy.json  endpoint-check.sh  replace-test.sh`** |
| 4.3 배포 | `helm --kube-context iot-eks status iot -n iot \| grep STATUS` | **`STATUS: deployed`** |
| Pod | `kubectl --context iot-eks get deploy -n iot` | 3개 모두 **`2/2`** |
| PVC | `kubectl --context iot-eks get pvc -n iot verify-results` | **`Bound`** (4.3 verify에서 EBS가 생겼다) |
| verify가 돌고 있지 않은지 | `kubectl --context iot-eks get pods -n iot -l app.kubernetes.io/name=verify` | `Completed` · `Error`만 있거나 없음 (**`Running` 없음**) |
| EC2 개발 클러스터 | `aws ec2 describe-instances --filters Name=tag:Project,Values=step3 --query 'Reservations[].Instances[].State.Name' --output text` | **`stopped stopped stopped`** |
| WSL simulator | `pgrep -f 'python -m sim' \|\| echo 꺼짐` | **`꺼짐`** (센서 값이 들어오면 DynamoDB 건수가 바뀐다) |

> 4장 ~ 6장 사이에는 **센서 값을 보내지 않는다** (simulator · verify 모두 끔). 데이터가 들어오지 않아야 "바꾸기 전 = 바꾼 뒤"를 그대로 비교할 수 있다. 데이터가 들어오는 시험은 7장 verify에서 한다.

---

## 1. 만드는 것

```txt
                         ┌─ 사설 서브넷 2a ─ 경로 테이블 ─┬─ 0.0.0.0/0          → NAT (SQS · SNS · ECR · STS ...)
 노드 (Auto Mode)  ──────┤                                └─ pl-xxxx (DynamoDB) → vpce-xxxx ──▶ DynamoDB (iot_* 6개)
  sensor-worker ×2       └─ 사설 서브넷 2b ─ 경로 테이블 ─┬─ 0.0.0.0/0          → NAT
  dashboard-api ×2                                        └─ pl-xxxx (DynamoDB) → vpce-xxxx ──▶ (같은 엔드포인트)
  web ×2
  verify Job ── PVC verify-results ── EBS vol-xxxx (가용 영역 하나에 고정, 노드 밖 디스크)

 바꾸는 것            남아야 하는 것
 Pod 6개 (5장)   →   DynamoDB 4개 테이블 건수 · 지문
 노드 전부 (6장) →   EBS 볼륨 ID · 결과 파일 이름 · 크기 · 지문
```

| 자원 | 만드는 곳 | 요금 |
| --- | --- | --- |
| DynamoDB 게이트웨이 엔드포인트 `iot-step4-dynamodb` | `create-endpoints.sh` | **없음** (게이트웨이형) |
| 경로 테이블 줄 2개 (`pl-... → vpce-...`) | 엔드포인트를 만들 때 AWS가 | 없음 |
| 시험 Pod (`ep-*`, `data-check-results`) | 각 스크립트 (끝나면 지운다) | 노드 요금 안 |

| 정한 값 | 이유 |
| --- | --- |
| **게이트웨이** 엔드포인트 (인터페이스형 아님) | DynamoDB는 두 가지 다 된다. 게이트웨이형은 **무료**이고 경로 테이블 줄 하나라 DNS · 보안 그룹을 바꾸지 않는다. 인터페이스형은 시간당 요금 + 가용 영역마다 ENI. VPC 밖(온프레미스 등)에서 쓸 일이 없어 게이트웨이형이면 된다 |
| DynamoDB **만** | 이번 범위. 같은 방식의 S3 엔드포인트는 ECR 이미지 레이어 내려받기를 NAT 밖으로 빼는 용도라 데이터 유지와 관계가 없다 (필요하면 같은 스크립트에 서비스 이름 하나 추가) |
| **사설** 경로 테이블 2개에만 | DynamoDB를 부르는 것은 노드(사설 서브넷)의 Pod뿐이다. 공용 서브넷에는 ALB · NAT만 있다 |
| 엔드포인트 정책 **`iot_*` 테이블만** | 기본값은 "모두 허용". 이 VPC에서 다른 테이블로 가는 길을 막는다 (최소 권한). 앱 테이블 6개가 모두 `iot_*`라 앱은 영향 없다. 정책은 **권한을 주지 않는다**: IAM 역할(4.2)과 엔드포인트 정책 **둘 다** 허용해야 된다 |
| 시험 Pod `ep-deny-test` 거부 줄 | Pod Identity는 임시 자격 증명에 **세션 태그**(`kubernetes-pod-name` 등)를 붙인다. 엔드포인트 정책이 이 Pod 이름만 거부하면, 같은 역할 · 같은 SA인데 이름만 다른 Pod는 성공하고 이 Pod만 거부된다 → **엔드포인트 정책이 적용됐다 = 요청이 엔드포인트를 지났다**. 앱 Pod 이름과 겹치지 않아 남겨 둬도 된다 |
| CLI 스크립트로 (CloudFormation 아님) | 4.x 다른 스크립트와 같은 방식. 4.9에서 **VPC 스택보다 먼저** `create-endpoints.sh --delete` |
| 노드는 **NodeClaim을 지워서** 바꾼다 | Auto Mode가 노드를 바꾸는 방식 그대로다 (노드 비우기 → PDB 지키며 Pod 옮기기 → EC2 지우기). Auto Mode는 노드를 **최대 21일마다** 스스로 바꾼다 → 그때 일어날 일을 지금 미리 본다 |
| 비교 기준: **TTL 없는** 테이블 4개 | `iot_sensor_readings` · `iot_alert_dedup`은 TTL로 저절로 지워져 건수가 바뀐다 → 비교에서 뺀다 |
| SQS 버퍼 확인은 넣지 않는다 | 이번 범위는 DynamoDB · EBS. 큐는 4.7(자동 확장)에서 |

---

## 2. DynamoDB 엔드포인트 (`create-endpoints.sh`)

```bash
bash infra/step4/eks/create-endpoints.sh
```

**이렇게 보이면 성공** — 경로표 **2개**(각각 다른 NAT), 정책 **`AllowIotTablesOnly`** · **`DenyEndpointTestPod`**, **`만듦`**, 상태 **`available`**, 경로 2줄 모두 **`pl-... → vpce-...`**:

```txt
== 1/3 VPC · 사설 경로 테이블
VPC       vpc-04db11a86aedfc887 (iot-step4-vpc)
경로표    rtb-045536c0ef303056c    서브넷 subnet-04cb2887e7d5f7936 · 0.0.0.0/0 → nat-058b7530e11af045d
경로표    rtb-06d0816b7d8cdfa43    서브넷 subnet-006794fbd2c227204 · 0.0.0.0/0 → nat-0c9945838b75e6f5c

== 2/3 엔드포인트 정책 (iot_* 테이블만, 시험 Pod ep-deny-test 거부)
  AllowIotTablesOnly   Allow ap-northeast-2:111122223333:table/iot_*, ap-northeast-2:111122223333:table/iot_*/*
  DenyEndpointTestPod  Deny  aws:PrincipalTag/kubernetes-pod-name = ep-deny-test

== 3/3 게이트웨이 엔드포인트 com.amazonaws.ap-northeast-2.dynamodb
만듦      vpce-09af73b3cc39281a4
상태      available · 주소 목록(prefix list) pl-48a54021
경로      rtb-045536c0ef303056c    pl-48a54021 → vpce-09af73b3cc39281a4
경로      rtb-06d0816b7d8cdfa43    pl-48a54021 → vpce-09af73b3cc39281a4

확인: bash infra/step4/eks/endpoint-check.sh
```

| 보이는 것 | 뜻 |
| --- | --- |
| 경로표 2개 · NAT 2개 | 4.1 VPC는 가용 영역마다 사설 서브넷 · 경로 테이블 · NAT가 하나씩이다. 두 경로 테이블 모두에 엔드포인트를 붙인다 |
| `iot_*`, `iot_*/*` | 테이블 · 테이블 아래 자원(인덱스 · 스트림). 앱 테이블 6개가 모두 여기에 든다 |
| `pl-xxxxxxxx` | AWS가 관리하는 **DynamoDB 주소 대역 목록**(prefix list). 목적지가 이 목록 안이면 엔드포인트로, 아니면 그대로 NAT로 |
| `만듦` | 다시 실행하면 **`있음`** (정책 · 경로 테이블이 같으면 그대로, 다르면 **`바꿈`**) |
| 첫 실행 화면의 `경로 ... → None` | 만든 직후라 경로 줄이 아직 안 보였다 (바로 뒤 3장에서는 `vpce-...`). 지금 스크립트는 최대 1분 기다렸다가 보여 준다 → 위 출력 |

> **경로가 바뀌는 순간** 이미 NAT로 열려 있던 DynamoDB 연결이 끊길 수 있다. 앱(boto3)은 다시 연결해 재시도한다. sensor-worker가 그 사이 처리하던 메시지는 SQS가 다시 준다 (지금은 센서 값을 보내지 않으니 영향 없음).

콘솔 (그림을 남긴다, 계정 ID는 가린다):

| 화면 | 볼 것 |
| --- | --- |
| VPC > Endpoints > `iot-step4-dynamodb` | Type **Gateway**, Status **Available**, Service name `com.amazonaws.ap-northeast-2.dynamodb` |
| 같은 엔드포인트 > Route tables | 사설 경로 테이블 **2개** |
| 같은 엔드포인트 > Policy | `AllowIotTablesOnly` · `DenyEndpointTestPod` |
| VPC > Route tables > 사설 경로 테이블 > Routes | `pl-xxxx` → **`vpce-xxxx`**, `0.0.0.0/0` → `nat-xxxx` |

---

## 3. 엔드포인트를 지나는지 (`endpoint-check.sh`)

경로 테이블에 줄이 생긴 것만으로는 "실제로 그 길로 간다"까지 보이지 않는다. **엔드포인트 정책은 엔드포인트를 지나는 요청에만 적용된다** → 정책이 Pod 하나를 막으면 그 Pod의 요청이 엔드포인트를 지난 것이다.

```bash
bash infra/step4/eks/endpoint-check.sh
```

**이렇게 보이면 성공** — 2/4 **`있음`** 2줄, 3/4 **`안`**, 4/4 **`ep-allow-test` 성공** · **`ep-deny-test` 거부 (`explicit deny in a VPC endpoint policy`)**, 마지막 **`엔드포인트 확인 통과`**:

```txt
== 1/4 엔드포인트
  vpce-09af73b3cc39281a4 · Gateway · available
  정책 AllowIotTablesOnly   Allow
  정책 DenyEndpointTestPod  Deny

== 2/4 사설 경로 테이블
  있음   rtb-06d0816b7d8cdfa43          pl-48a54021 → vpce-09af73b3cc39281a4  (나머지 0.0.0.0/0 → nat-0c9945838b75e6f5c)
  있음   rtb-045536c0ef303056c          pl-48a54021 → vpce-09af73b3cc39281a4  (나머지 0.0.0.0/0 → nat-058b7530e11af045d)

== 3/4 DynamoDB 주소가 주소 목록 안에 있는지
  pl-48a54021 = 2개 대역: 35.71.109.0/24 52.94.6.0/24
  안     dynamodb.ap-northeast-2.amazonaws.com 35.71.109.0 35.71.109.0/24

== 4/4 Pod → DynamoDB (SA dashboard-api, 이름만 다른 Pod 2개)
  Ready     pod/ep-allow-test · pod/ep-deny-test
  성공   ep-allow-test                  scan iot_thresholds → Count 3
  거부   ep-deny-test                   explicit deny in a VPC endpoint policy (정상: 엔드포인트를 지났다)

엔드포인트 확인 통과
```

| 보이는 것 | 뜻 |
| --- | --- |
| 2/4 `있음` 2줄 | 두 가용 영역 모두 DynamoDB 목적지는 엔드포인트, 나머지(SQS · SNS · ECR 등)는 여전히 NAT |
| 3/4 `안` | DynamoDB 이름이 가리키는 주소가 `pl-...` 대역 안이다. **게이트웨이 엔드포인트는 DNS를 바꾸지 않는다** (주소는 그대로, 길만 바뀐다) |
| `Count 3` | 임계치 3종(온도 · 습도 · 전력). 역할(4.2) · 엔드포인트 정책(`iot_*`) 둘 다 허용 |
| `explicit deny in a VPC endpoint policy` | 같은 SA · 같은 역할인데 이 Pod만 거부됐다. 이유는 Pod 이름 하나 (세션 태그 `kubernetes-pod-name`) → **엔드포인트 정책이 적용됐다 = 엔드포인트를 지났다**. NAT로 나갔다면 이 정책은 적용되지 않는다 |

> 3장 4/4의 거부 메시지에는 `arn:aws:sts::<계정 ID>:assumed-role/...` 이 나온다 → 그림을 올릴 때 계정 ID를 가린다.

> WSL에서 `aws dynamodb scan ...` 을 하면 그대로 된다. WSL은 VPC 밖이라 엔드포인트를 지나지 않는다 (정책도 적용되지 않는다).

---

## 4. 지금 데이터 기록 (`data-check.sh save`)

바꾸기 전 상태를 `~/.iot-step4/data-전.txt` 에 적는다. EBS 안의 결과 파일은 verify Job과 **같은 사용자(uid 10001)** 로 PVC를 붙인 Pod(`data-check-results`)로 **읽기만** 하고 지운다.

```bash
bash infra/step4/eks/data-check.sh save 전
```

**이렇게 보이면 성공** — DynamoDB **4줄**, EBS **`vol-...` · `ap-northeast-2b`**, 결과 파일 **1개 이상**, 마지막 **`기록 .../data-전.txt`**:

```txt
== 1/3 DynamoDB (TTL 없는 테이블 4개)
dynamodb iot_thresholds     건수 3     지문 ab0fa99a39a2
dynamodb iot_sensor_state   건수 6     지문 7a8212fece5e
dynamodb iot_anomalies      건수 72    지문 ef935d43d9d1
dynamodb iot_alert_history  건수 56    지문 c4747df0c351

== 2/3 EBS (PVC verify-results)
ebs      verify-results vol-0b7699bb0e6d49d14 · 1Gi · 가용 영역 ap-northeast-2b

== 3/3 결과 파일 (verify와 같은 uid 10001로 PVC를 붙인 Pod data-check-results, 읽기만)
  EBS가 붙을 노드를 기다린다 (그 가용 영역에 노드가 없으면 Auto Mode가 만든다, 1 ~ 3분)
파일     verify-20261124T042435Z.log             977 바이트 지문 c520a1ad172e
파일     verify-20261124T063958Z.log            2817 바이트 지문 92f1c8a6c858
  (2개, 읽은 노드 i-0e284c724d15592ed)

기록      /home/python/.iot-step4/data-전.txt
```

| 보이는 것 | 뜻 |
| --- | --- |
| `건수` · `지문` | 지문 = 테이블의 모든 항목을 정렬한 JSON의 sha256 앞 12자리. **값이 하나라도 바뀌면 달라진다** |
| `iot_sensor_state 6` | 센서 6개의 최신 상태 (마지막 verify가 남긴 값) |
| `iot_anomalies` · `iot_alert_history` | 지금까지 쌓인 이상징후 · 알림 이력 (EC2 · EKS verify 모두) |
| `vol-...` · `ap-northeast-2b` | 4.3 첫 verify Pod가 놓인 가용 영역에 만들어진 EBS. **이 가용 영역의 노드에만 붙는다** |
| `verify-20261124T042435Z.log 977` | 4.3 **첫 실행(실패)** 기록. 뒤 파일이 다시 실행한 **16/16** 기록 |

> 결과 파일 이름 · 개수는 4.3에서 verify를 몇 번 돌렸는지에 따라 다르다.

---

## 5. 앱 Pod 바꾸기 (`replace-test.sh pods`)

Deployment 3개를 `rollout restart` 한다. 롤링(3.9: `maxUnavailable: 0`)이라 **새 Pod가 Ready가 된 뒤** 옛 Pod를 끈다.

```bash
bash infra/step4/eks/replace-test.sh pods
```

**이렇게 보이면 성공** — 3/3 **`옛 Pod 남음 0개`** · **`Ready 6/6`** · **`200`**:

```txt
== 1/3 지금 Pod
POD                              STATUS      NODE                  START
dashboard-api-8694d656df-5hv7r   Running     i-03fcfef98fe842b6d   2026-11-24T03:21:27Z
dashboard-api-8694d656df-nshgs   Running     i-0e284c724d15592ed   2026-11-24T03:21:27Z
sensor-worker-8f87666c7-4kbj9    Running     i-0e284c724d15592ed   2026-11-24T03:21:28Z
sensor-worker-8f87666c7-kclwp    Running     i-03fcfef98fe842b6d   2026-11-24T03:21:27Z
web-6976fd87d4-jl922             Running     i-03fcfef98fe842b6d   2026-11-24T03:21:27Z
web-6976fd87d4-tr5gf             Running     i-0e284c724d15592ed   2026-11-24T03:21:27Z

== 2/3 rollout restart (Deployment 3개, 롤링: 새 Pod가 Ready가 된 뒤 옛 Pod를 끈다)
다시 띄움 dashboard-api  (0m23s)
다시 띄움 sensor-worker  (0m40s)
다시 띄움 web            (0m16s)

== 3/3 바뀐 뒤 (1m24s)
POD                              STATUS      NODE                  START
dashboard-api-b9cfc7c7b-5fq24    Running     i-03fcfef98fe842b6d   2026-11-24T07:15:44Z
dashboard-api-b9cfc7c7b-qvlk4    Running     i-0e284c724d15592ed   2026-11-24T07:15:32Z
sensor-worker-6f6674b5d-s7znx    Running     i-0e284c724d15592ed   2026-11-24T07:15:57Z
sensor-worker-6f6674b5d-z7qjq    Running     i-03fcfef98fe842b6d   2026-11-24T07:16:16Z
web-76b7966849-jbzj6             Running     i-03fcfef98fe842b6d   2026-11-24T07:16:46Z
web-76b7966849-qqdjw             Running     i-0e284c724d15592ed   2026-11-24T07:16:37Z

옛 Pod 남음 0개 · Ready 6/6 · WSL → ALB /api/thresholds 200
```

데이터를 다시 적고 비교한다:

```bash
bash infra/step4/eks/data-check.sh save Pod교체후
bash infra/step4/eks/data-check.sh compare 전 Pod교체후
```

**이렇게 보이면 성공** — 모든 줄 **`같음`**, 마지막 **`데이터 그대로`**:

```txt
== 비교 전 → Pod교체후
  같음   dynamodb iot_alert_history                   건수 56    지문 c4747df0c351
  같음   dynamodb iot_anomalies                       건수 72    지문 ef935d43d9d1
  같음   dynamodb iot_sensor_state                    건수 6     지문 7a8212fece5e
  같음   dynamodb iot_thresholds                      건수 3     지문 ab0fa99a39a2
  같음   ebs verify-results                           vol-0b7699bb0e6d49d14 · 1Gi · 가용 영역 ap-northeast-2b
  같음   파일 verify-20261124T042435Z.log               977 바이트 지문 c520a1ad172e
  같음   파일 verify-20261124T063958Z.log              2817 바이트 지문 92f1c8a6c858

  [전] 노드 i-03fcfef98fe842b6d(ap-northeast-2b) i-0e284c724d15592ed(ap-northeast-2b)
  [전] Pod dashboard-api-8694d656df-5hv7r dashboard-api-8694d656df-nshgs sensor-worker-8f87666c7-4kbj9 ...
  [Pod교체후] 노드 i-03fcfef98fe842b6d(ap-northeast-2b) i-0e284c724d15592ed(ap-northeast-2b)
  [Pod교체후] Pod dashboard-api-b9cfc7c7b-5fq24 dashboard-api-b9cfc7c7b-qvlk4 sensor-worker-6f6674b5d-s7znx ...

데이터 그대로 (7개 같음)
```

| 보이는 것 | 뜻 |
| --- | --- |
| 첫 실행 화면의 `verify-gxlxq-8mh7x`(Succeeded) · `verify-jzfj9-w5q6r`(Failed) · `옛 Pod 남음 2개` | 4.3에서 끝난 **verify Job Pod 2개**까지 셌다 (Deployment가 아니라 다시 뜨지 않는다). 앱 Pod 6개는 모두 바뀌었다. 지금 스크립트는 Job Pod를 빼고 센다 → 위 출력 |
| Pod 이름이 모두 바뀜 | 새 Pod = 새 컨테이너. 컨테이너 안에는 아무것도 남기지 않는다 (읽기 전용 루트 파일 시스템, 3.10) |
| DynamoDB `같음` | 상태 · 이력은 처음부터 **클러스터 밖**(DynamoDB)에 있다. 새 Pod가 같은 테이블을 읽는다 |
| 새 Pod가 뜰 때 init container `check-dynamodb` 통과 | 새 Pod도 **엔드포인트를 지나** DynamoDB를 읽었다 (2장 이후 사설 서브넷의 DynamoDB 요청은 모두 엔드포인트) |
| `ebs` · `파일` `같음` | Pod를 바꿔도 PVC · EBS는 그대로 (verify Pod는 이 단계에서 돌지 않는다) |

---

## 6. 노드 바꾸기 (`replace-test.sh node all`)

지금 있는 노드의 **NodeClaim**을 하나씩 지운다. NodeClaim은 Auto Mode가 만든 노드 하나를 가리키는 Kubernetes 자원이다. 지우면 Auto Mode가:

1. 노드에 새 Pod가 못 오게 막고(taint), Pod를 내보낸다(drain). **PDB(`minAvailable: 1`)를 지킨다** → 앱마다 Pod 하나는 늘 살아 있다
2. 갈 곳이 없는 Pod가 `Pending`이면 **새 노드**를 만든다 (1 ~ 2분)
3. 빈 노드의 EC2를 지운다

하나가 끝나야(옛 노드 없어짐 + Pod 6개 Ready) 다음 노드로 간다. 노드 2대면 **5 ~ 10분** 걸린다.

```bash
bash infra/step4/eks/replace-test.sh node all
```

**이렇게 보이면 성공** — NodeClaim마다 **`끝 ... (옛 노드 없어짐, Pod 모두 Ready)`**, 3/3 NodeClaim 이름 · 노드 이름이 **모두 새것**, **`Ready 6/6`** · **`200`**:

```txt
== 1/3 지금 노드 (NodeClaim = Auto Mode가 만든 노드 하나)
NODECLAIM               NODE                  TYPE        ZONE              READY   CREATED
general-purpose-957sx   i-0e284c724d15592ed   c5a.large   ap-northeast-2b   True    2026-11-24T03:20:59Z
general-purpose-hmhjn   i-03fcfef98fe842b6d   c5a.large   ap-northeast-2b   True    2026-11-24T03:20:59Z
...

== 2/3 바꾸기 (2개, 하나씩)

== NodeClaim general-purpose-957sx 지우기 (노드 i-0e284c724d15592ed)
지움 요청 general-purpose-957sx → 노드를 비우고(drain) EC2를 지운다 · 갈 곳 없는 Pod는 Auto Mode가 새 노드를 만들어 옮긴다
  0m14s   노드 2대 · 옛 노드 남음 · Ready Pod 5/6
  0m26s   노드 1대 · 옛 노드 남음 · Ready Pod 6/6
  0m39s   노드 1대 · 옛 노드 없어짐 · Ready Pod 6/6
끝        0m39s (옛 노드 없어짐, Pod 모두 Ready)

== NodeClaim general-purpose-hmhjn 지우기 (노드 i-03fcfef98fe842b6d)
지움 요청 general-purpose-hmhjn → 노드를 비우고(drain) EC2를 지운다 · 갈 곳 없는 Pod는 Auto Mode가 새 노드를 만들어 옮긴다
  0m13s   노드 1대 · 옛 노드 남음 · Ready Pod 3/6
  0m25s   노드 3대 · 옛 노드 남음 · Ready Pod 3/6
  0m38s   노드 3대 · 옛 노드 남음 · Ready Pod 4/6
  1m02s   노드 3대 · 옛 노드 남음 · Ready Pod 5/6
  1m15s   노드 2대 · 옛 노드 없어짐 · Ready Pod 6/6
끝        1m15s (옛 노드 없어짐, Pod 모두 Ready)

== 3/3 바뀐 뒤 (1m59s)
NODECLAIM               NODE                  TYPE        ZONE              READY   CREATED
general-purpose-4mxzf   i-010556080d28731d3   c5a.large   ap-northeast-2b   True    2026-11-24T07:54:52Z
general-purpose-d78dz   i-093a87bcc53ca7a76   c5a.large   ap-northeast-2b   True    2026-11-24T07:54:52Z
...

Ready 6/6 · WSL → ALB /api/thresholds 200
```

| 보이는 것 | 뜻 |
| --- | --- |
| 첫 번째 노드: 39초, **노드 1대**로 | 남은 노드에 자리가 있어 Auto Mode가 **새 노드 없이** Pod를 옮겼다 (같은 앱 Pod 2개가 한 노드에. 분산 규칙은 노드가 하나뿐이면 막지 않는다) |
| 두 번째 노드: 1분 15초, `Ready Pod 3/6` → 새 노드 2대 | 마지막 노드라 갈 곳이 없어 Pod가 `Pending` → Auto Mode가 **새 노드 2대**(분산 규칙)를 만들었다. Ready가 3까지 내려갔지만 PDB(`minAvailable: 1`) 때문에 **앱마다 1개는 남았다** |
| `Ready Pod 5/6` | 옛 노드에서 나온 Pod가 새 자리에서 뜨는 중. PDB 때문에 **앱마다 하나는 살아 있다** (화면 · API가 끊기지 않는다. 실패 0 측정은 4.6) |
| `노드 3대` (잠깐) | 새 노드가 먼저 생기고 옛 노드가 나중에 없어진다 |
| 노드 수 · 가용 영역 · 유형 | **Auto Mode가 고른다.** 남은 노드에 자리가 있으면 새 노드 없이 옮기기도 한다 → 노드가 1대가 되거나, 다른 가용 영역(2a)에 생길 수 있다. 모두 정상 |
| NodeClaim · 노드 이름이 모두 새것 | EC2가 새로 만들어졌다 (OS · 디스크 모두 새것). 이 노드들에는 이전 데이터가 없다 |

데이터를 다시 적고 비교한다:

```bash
bash infra/step4/eks/data-check.sh save 노드교체후
bash infra/step4/eks/data-check.sh compare 전 노드교체후
```

**이렇게 보이면 성공** — 모든 줄 **`같음`** (특히 **`ebs verify-results vol-...` 같은 볼륨 ID**), 노드 줄은 **이름이 모두 다름**, 마지막 **`데이터 그대로`**:

```txt
== 비교 전 → 노드교체후
  같음   dynamodb iot_alert_history                   건수 56    지문 c4747df0c351
  같음   dynamodb iot_anomalies                       건수 72    지문 ef935d43d9d1
  같음   dynamodb iot_sensor_state                    건수 6     지문 7a8212fece5e
  같음   dynamodb iot_thresholds                      건수 3     지문 ab0fa99a39a2
  같음   ebs verify-results                           vol-0b7699bb0e6d49d14 · 1Gi · 가용 영역 ap-northeast-2b
  같음   파일 verify-20261124T042435Z.log               977 바이트 지문 c520a1ad172e
  같음   파일 verify-20261124T063958Z.log              2817 바이트 지문 92f1c8a6c858

  [전] 노드 i-03fcfef98fe842b6d(ap-northeast-2b) i-0e284c724d15592ed(ap-northeast-2b)
  [노드교체후] 노드 i-010556080d28731d3(ap-northeast-2b) i-093a87bcc53ca7a76(ap-northeast-2b)
  ...

데이터 그대로 (7개 같음)
```

| 보이는 것 | 뜻 |
| --- | --- |
| `ebs ... vol-...` 같음 | 노드가 모두 바뀌어도 **같은 EBS 볼륨**이다. EBS는 노드 디스크가 아니라 따로 있는 디스크이고, 쓰는 Pod가 놓인 노드에 그때그때 붙는다 |
| `파일 ...` 지문 같음 | 디스크 안의 내용도 그대로다 |
| `data-check-results` Pod가 놓인 노드 | **EBS와 같은 가용 영역(2b)** 의 노드. 새 노드가 모두 2a라면 Auto Mode가 2b 노드를 하나 더 만든다 (1 ~ 3분) |

> step3(local-path)이었다면 결과 파일은 **노드 폴더**(`/opt/local-path-provisioner/...`)에 있었다 → 노드를 바꾸면 사라진다 (8장).

콘솔 (그림을 남긴다):

| 화면 | 볼 것 |
| --- | --- |
| EKS > `iot-eks` > 컴퓨팅 > 노드 | 새 노드 2대(`i-0105...` · `i-093a...`) c5a.large · 온디맨드 · **Auto Mode** · `general-purpose` · 준비 완료 |
| EC2 > Instances | (11/24 확인) Auto Mode가 만든 노드는 **EC2 인스턴스 화면에서 보이지 않았다** → EKS 노드 화면으로 본다 |
| EC2 > Volumes > `vol-...`(4장 ID) | 같은 볼륨, Availability Zone **ap-northeast-2b**, 노드 교체 중 **In-use ↔ Available** (붙는 Pod가 없으면 Available) |

---

## 7. verify 16/16과 결과 파일

바뀐 Pod · 노드로 4.3과 같은 verify를 돌린다. 이번에는 **데이터가 들어온다** (센서 값 · 이상징후 · 알림).

```bash
bash infra/step4/eks/verify-eks.sh
bash infra/step4/eks/data-check.sh save 끝
bash infra/step4/eks/data-check.sh compare 전 끝
```

**이렇게 보이면 성공** — verify **`결과: 16개 중 16개 통과`** · **`Complete`**, 비교에서 EBS · 옛 결과 파일 **`같음`**, 결과 파일 **`새로` 1개**, DynamoDB 상태 · 이력 줄은 **`다름`**(verify가 썼다):

```txt
== 3/4 결과 (노드 · EBS 준비 1 ~ 3분 + 검증 10분 안팎)
결과 파일: /results/verify-20261124T080749Z.log (노드 i-093a87bcc53ca7a76, uid 10001)
결과: 16개 중 16개 통과
NAME           STATUS
verify-gpc4m   Complete
...

== 비교 전 → 끝
  다름   dynamodb iot_alert_history                   건수 63    지문 1803d0208402
                                                      (전: 건수 56    지문 c4747df0c351)
  다름   dynamodb iot_anomalies                       건수 81    지문 35c9e8c347bc
                                                      (전: 건수 72    지문 ef935d43d9d1)
  다름   dynamodb iot_sensor_state                    건수 6     지문 7a3e4e83e46c
                                                      (전: 건수 6     지문 7a8212fece5e)
  같음   dynamodb iot_thresholds                      건수 3     지문 ab0fa99a39a2
  같음   ebs verify-results                           vol-0b7699bb0e6d49d14 · 1Gi · 가용 영역 ap-northeast-2b
  같음   파일 verify-20261124T042435Z.log               977 바이트 지문 c520a1ad172e
  같음   파일 verify-20261124T063958Z.log              2817 바이트 지문 92f1c8a6c858
  새로   파일 verify-20261124T080749Z.log              2817 바이트 지문 edb6d4b23b3f

다른 곳 3개 → 10장 (4.4 runbook)
```

| 보이는 것 | 뜻 |
| --- | --- |
| `16개 중 16개 통과` | 새 Pod · 새 노드 · **엔드포인트를 지나는 DynamoDB**로 전체 경로가 그대로 동작한다 |
| `iot_sensor_state` · `iot_anomalies` · `iot_alert_history` **다름** | **정상.** verify가 센서 값을 보내 상태가 바뀌고 이상징후 · 알림이 늘었다 (건수가 **늘기만** 하면 된다) |
| `iot_thresholds` 같음 | 임계치는 verify가 읽기만 한다 |
| 옛 결과 파일 `같음`, `새로` 1개 | 새 verify Pod(새 노드)가 **같은 EBS**에 이어 썼다. 앞의 파일은 그대로 |

> 여기서 나오는 `다른 곳 3개 → 10장` 은 위 표대로 **정상**이다. 비교 스크립트는 "바뀐 곳이 있다"만 알려 준다 (verify가 썼는지는 판단하지 않는다).

---

## 8. step3과 비교

| 항목 | EC2 (step3) | EKS (4.4) | 노드를 바꾸면 |
| --- | --- | --- | --- |
| DynamoDB로 가는 길 | 공용 서브넷 노드 → 인터넷 게이트웨이 | 사설 서브넷 노드 → **게이트웨이 엔드포인트** (NAT 안 거침) | 같다 (경로 테이블은 서브넷 단위) |
| DynamoDB 접근 범위 | IAM 사용자 키 (정책) | IAM 역할(Pod Identity, 4.2)과 **엔드포인트 정책 `iot_*`** | 같다 |
| 앱 상태 · 이력 | DynamoDB | DynamoDB (같은 테이블) | **그대로** |
| verify 결과 파일 | `local-path` → **노드 폴더** | **EBS** (노드 밖 디스크, 가용 영역 하나) | step3: **사라진다** / EKS: **그대로** |
| 노드 교체 | 사람이 (EC2 3대 고정, `kubeadm join`) | Auto Mode (NodeClaim, 최대 21일마다 스스로) | — |
| 결과 파일을 쓰는 Pod 위치 | `local-path` 노드 하나에 묶임 | EBS 가용 영역(2b)의 아무 노드 | 2b에 노드가 없으면 Auto Mode가 만든다 |

---

## 9. 요금

| 자원 | 요금 (서울, 대략) | 4.4 끝 상태 |
| --- | --- | --- |
| DynamoDB 게이트웨이 엔드포인트 | **없음** | 1개 (계속) |
| NAT 처리 데이터 | GB당 요금 | **DynamoDB 몫만큼 줄어든다** (SQS · SNS · ECR은 그대로 NAT) |
| 노드 | 4.3과 같음 (c5a.large 2대 안팎) | 교체 중 **몇 분 동안 1대 더** |
| EBS gp3 1Gi | 월 약 \$0.1 | 같은 1개 |
| **합계** | **4.3과 같다 (시간당 약 \$0.45)** | 4.9에서 청구서로 확인 |

```bash
bash infra/step4/eks/status.sh
```

**이렇게 보이면 성공** — 노드 **2대 안팎**, EBS(PV) **1개** (교체 뒤에도 늘지 않는다):

```txt
== 시간당 요금이 나가는 자원
노드 (EC2)             2대  c5a.large c5a.large
EBS (PV)               1개
NAT 게이트웨이         2개
로드밸런서             1개 application:k8s-iot-iotgw-53a56e6d48
탄력적 IP (NAT)        2개
```

> **4.9에서 지우는 순서**: `create-endpoints.sh --delete` → (클러스터) → VPC 스택. 엔드포인트가 남아 있으면 VPC 스택이 지워지지 않는다.

---

## 10. 문제 해결

| 증상 | 원인 | 해결 |
| --- | --- | --- |
| 2장 `VPC 스택 iot-step4-vpc 이 없다` | 4.1 VPC를 지웠다 · 이름이 다르다 | `aws cloudformation describe-stacks --stack-name iot-step4-vpc` |
| 2장 `사설 서브넷이 2개가 아니다` | 서브넷 태그 `kubernetes.io/role/internal-elb` 가 없다 | 4.1 2장 서브넷 표 확인 |
| 2장 `create-vpc-endpoint` `RouteAlreadyExists` | 같은 경로 테이블에 DynamoDB 엔드포인트가 이미 있다 (콘솔에서 만든 것 등) | VPC > Endpoints 에서 확인 → 하나만 남기고 지운 뒤 다시 |
| 3장 2/4 `없음` | 그 경로 테이블에 안 붙었다 | `create-endpoints.sh` 다시 (`바꿈 ... 경로 테이블 +1`) |
| 3장 3/4 `밖` | DNS가 다른 주소를 줬다 (드묾) · prefix list 갱신 중 | 몇 분 뒤 다시. 계속이면 `getent ahostsv4 dynamodb.ap-northeast-2.amazonaws.com` 과 2/4의 대역 비교 |
| 3장 4/4 `ep-allow-test` `AccessDenied` | 엔드포인트 정책 `AllowIotTablesOnly` 의 계정 · 리전이 다르다 · 역할 권한(4.2) | `aws ec2 describe-vpc-endpoints --vpc-endpoint-ids <ID> --query 'VpcEndpoints[0].PolicyDocument' --output text` 의 ARN 확인. `with an explicit deny in a VPC endpoint policy` 가 아니라 `no VPC endpoint policy allows` 면 정책의 Resource가 틀렸다 |
| 3장 4/4 `ep-deny-test` 가 **성공** (거부되지 않음) | 요청이 엔드포인트를 지나지 않았다 (경로) · 세션 태그가 없다 | 2/4 `있음`인지. Pod Identity 연결의 세션 태그가 꺼져 있지 않은지: `aws eks describe-pod-identity-association --cluster-name iot-eks --association-id <ID> --query association.disableSessionTags` (**false**여야) |
| 3장 4/4 `Unable to locate credentials` | SA `dashboard-api` 의 Pod Identity 연결이 없다 | 4.2 6장 `pod-identity-test.sh` |
| 2장 뒤 앱 로그에 DynamoDB 연결 오류 몇 줄 | 경로가 바뀌는 순간 기존 연결이 끊겼다 | 정상 (재시도). 계속되면 3장 |
| 4장 `PVC verify-results 가 아직 Bound가 아니다` | 4.3 verify를 안 돌렸다 | 4.3 6장 `verify-eks.sh` |
| 4장 `PVC를 쓰는 Pod가 있다` | verify Job이 도는 중 (EBS는 한 노드에만 붙는다, RWO) | verify가 끝난 뒤 다시 |
| 4장 3/3에서 오래 멈춤 (5분 뒤 timed out) | EBS 가용 영역(2b)에 노드가 안 생긴다 | `kubectl --context iot-eks describe pod -n iot data-check-results` 의 Events, `kubectl --context iot-eks get nodeclaims` |
| 4장 3/3 `sh: line 1: cd: /results: Permission denied` · `exit code 1` | (11/24 첫 실행) 결과 파일 Pod가 PVC를 **읽기 전용**으로 붙였다. 노드 OS(Bottlerocket)는 **SELinux**를 쓰고, 볼륨에는 마지막에 붙은 verify Pod의 라벨이 남아 있다. 읽기 전용이면 새 Pod 라벨로 바꿔 붙이지 못해 root여도 막힌다 (`ls -l` 의 권한 끝 `.` 이 SELinux 라벨 표시) | `git pull` 후 다시 (verify Job과 같은 uid 10001 · fsGroup 10001로, 쓰기 가능하게 붙이고 읽기만 한다) |
| 4장 3/3 `Multi-Attach error` | 이전 Pod가 아직 EBS를 놓지 않았다 | 1 ~ 2분 뒤 다시 |
| 5장 `rollout status` `timed out` | 새 Pod가 Ready가 안 된다 | `kubectl --context iot-eks get pods -n iot`, 4.3 10장의 Pod 줄들 |
| 5장 · 6장 비교에서 DynamoDB `다름` | 그 사이 데이터가 들어왔다 (simulator · verify가 켜져 있었다 · EC2 sensor-worker가 켜져 있었다) | 0장 확인 후 4장부터 다시 |
| 6장 `15분 안에 끝나지 않았다` | Pod가 못 옮겨 간다 (PDB · 자원) · 새 노드가 안 생긴다 | `kubectl --context iot-eks get pods -n iot -o wide`, `kubectl --context iot-eks get events -n iot --sort-by=.lastTimestamp \| tail -n 20`, `kubectl --context iot-eks describe nodeclaim <이름>` |
| 6장 옛 노드가 `SchedulingDisabled` 로 오래 남음 | PDB 때문에 내보내지 못하는 Pod가 있다 (다른 Pod가 아직 Ready가 아니다) | 정상이면 몇 분 안에 풀린다. `kubectl --context iot-eks get pdb -n iot` 의 ALLOWED DISRUPTIONS |
| 6장 비교에서 `ebs ... 다름` (볼륨 ID가 바뀜) | PVC를 지웠다가 다시 만들었다 | 이 경우 옛 결과 파일은 없어진다. `kubectl --context iot-eks get pv` 로 Released 볼륨 확인 |
| 7장 verify `Pending` (`volume node affinity conflict`) | EBS 가용 영역(2b)에 노드가 없다 | Auto Mode가 2b에 노드를 만든다 (몇 분). 4.6에서 다룬다 |

> **되돌리기** (4.4 것만): `bash infra/step4/eks/create-endpoints.sh --delete` → DynamoDB 요청이 다시 NAT로 간다 (앱은 그대로 동작). 노드 · Pod 교체는 되돌릴 것이 없다. 기록 파일은 `~/.iot-step4/`.

---

## 11. 결과 요약

| 확인 | 결과 | 장 |
| --- | --- | --- |
| 엔드포인트 | DynamoDB 게이트웨이 엔드포인트, 사설 경로 테이블 **2개**, 정책 **`iot_*`만** | 2장 |
| 엔드포인트를 지나는지 | 같은 역할의 Pod 중 `ep-deny-test`만 **`explicit deny in a VPC endpoint policy`** | 3장 |
| Pod 교체 | Pod **6개 모두 새것**, 데이터 **그대로** (7개 같음) | 5장 |
| 노드 교체 | 노드 **모두 새것**, EBS **같은 볼륨 ID**, 결과 파일 **그대로** | 6장 |
| verify | **16개 중 16개 통과**, 옛 결과 파일과 **새 파일 1개** | 7장 |

### 상태 (시작 → 끝)

| 항목 | 시작 (4.3 끝) | 끝 (4.4) |
| --- | --- | --- |
| 사설 서브넷 → DynamoDB | NAT | **게이트웨이 엔드포인트** `iot-step4-dynamodb` |
| 앱 Pod | 4.3에서 뜬 6개 | **모두 새것** 6개 (rollout restart · 노드 교체) |
| 노드 | 4.3에서 생긴 2대 | **모두 새것** (Auto Mode가 고른 수 · 가용 영역) |
| EBS `verify-results` | 1개 (2b) | **같은 볼륨** (결과 파일 +1) |
| DynamoDB | 4.3 verify까지의 데이터 | 그대로 + 7장 verify가 쓴 것 |
| chart · release | 0.3.1 · REVISION 2 | **그대로** (4.4는 chart를 바꾸지 않는다) |

### 실제 실행 결과 (11/24)

| 항목 | 결과 |
| --- | --- |
| 실행 날짜 | 2026-11-24 (KST 16 ~ 17시) |
| 2장 엔드포인트 ID · prefix list | `vpce-09af73b3cc39281a4` (Gateway, available), `pl-48a54021`, 사설 경로 테이블 2개 |
| 3장 prefix list 대역 · DynamoDB 주소 · 거부 메시지 | 대역 **2개** (`35.71.109.0/24` · `52.94.6.0/24`), DynamoDB `35.71.109.0` **안**, `ep-allow-test` Count 3 · `ep-deny-test` **explicit deny in a VPC endpoint policy** |
| 4장 테이블 건수 · 결과 파일 수 | thresholds 3 · sensor_state 6 · anomalies 72 · alert_history 56, 결과 파일 **2개** (977 · 2817바이트). 첫 시도는 SELinux로 `Permission denied` → 스크립트 수정 |
| 5장 다시 띄운 시간 · 비교 | dashboard-api 23초 · sensor-worker 40초 · web 16초 (전체 1분 24초), 앱 Pod 6개 모두 새것, **7개 같음** |
| 6장 노드 교체 시간 · 새 노드 · 비교 | 첫 노드 39초(새 노드 없이 옮김), 두 번째 1분 15초(새 노드 2대), 전체 **1분 59초**. 새 노드 2대 c5a.large · **둘 다 2b**, **7개 같음** (EBS 같은 볼륨) |
| 7장 verify · 비교 | 새 노드 `i-093a87bcc53ca7a76`에서 **16개 중 16개 통과**. anomalies 72 → 81, alert_history 56 → 63, 옛 결과 파일 2개 같음, **새로 1개** (`080749Z`) |
| 9장 시간당 자원 | 노드 2대 · EBS 1개 · NAT 2개 · 로드밸런서 1개 · 탄력적 IP 2개 → 4.3과 같다 (시간당 약 \$0.45) |

다음 단계: **4.5 Secrets Manager** — 시뮬레이터(verify) 인증서를 Secrets Manager로 옮기고 Pod Identity로 가져온다.
