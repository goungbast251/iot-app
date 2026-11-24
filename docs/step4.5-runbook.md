# step4.5 Secrets Manager

verify Job(시뮬레이터)이 쓰는 **IoT 장치 인증서 3개**(CA · 인증서 · 개인키)를 K8s Secret에서 **AWS Secrets Manager**로 옮긴다. verify Pod의 **init container**가 Pod Identity(SA `verify`)로 비밀을 받아 **메모리 볼륨** `/certs`에 쓰고, verify는 4.3과 같은 경로에서 파일을 읽는다. 옮긴 뒤 EKS의 K8s Secret `iot-device-cert`는 지운다. 개인키가 클러스터(etcd) 안에 남지 않는다.

| 이번에 하는 것 | 결과 |
| --- | --- |
| chart 수정 (iot-manifests) | `verify.certSource: secretsmanager` (values-eks.yaml) → init container `fetch-cert` · 메모리 볼륨. **EC2 렌더링은 그대로**. chart **0.4.0** |
| `create-secret.sh` | 비밀 **`iot/verify-device-cert`** (JSON `ca` · `cert` · `key`), 역할 **`iot-step4-verify-role`** (이 비밀 하나만 `GetSecretValue`), 연결 **`iot/verify`** |
| `secret-check.sh` | 비밀 값 지문 = 로컬 파일 지문 **`같음` 3개**, SA `verify` **성공** · SA `dashboard-api` **`AccessDeniedException`** |
| K8s Secret 지우기 | `secret/iot-device-cert` **없음**, `check-cluster.sh` 3/5 · 4/5 **됨** |
| `verify-eks.sh` | **`인증서 3개 받음 (Secrets Manager ...)`** → **16개 중 16개 통과** |

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. 명령은 **모두 WSL**에서, **레포 맨 위(`~/iot-cloud/iot-app`)**에서 실행한다.
- 상자마다 **"이렇게 보이면 성공"** 출력이 있다. 다르면 8. 문제 해결에서 같은 증상을 찾는다.
- 비밀 1개는 **월 약 \$0.40**이다 → 7장. 비밀 **값은 화면에 나오지 않는다** (지문만). **EC2 개발 클러스터는 정지 상태 그대로.**

> **각 장의 출력은 실행 전에 만든 예시다.** 11/24 실제 결과는 9장 "실제 실행 결과"에 있다 (verify 16/16).<br />
> 계정 ID(`111122223333`) · ARN 끝 6글자 · 버전 ID · 지문 · 노드 이름 · 시각은 내 화면과 다르다. **굵은 글자**가 같으면 성공이다.<br />
> 화면 그림을 노션에 올릴 때 **계정 ID는 가린다** (2장 ARN · 3장 거부 메시지에 나온다). 콘솔의 **"Retrieve secret value"는 누르지 않는다** (개인키가 화면에 나온다).

---

## 목차

- 0장 시작 전에
- 1장 만드는 것
- 2장 비밀 · 역할 · 연결 (`create-secret.sh`)
- 3장 비밀과 권한 확인 (`secret-check.sh`)
- 4장 K8s Secret 지우기 (`check-cluster.sh`)
- 5장 verify 16/16 (Secrets Manager에서 받은 인증서)
- 6장 step3과 비교
- 7장 요금
- 8장 문제 해결
- 9장 결과 요약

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
| 최신 코드 | `ls infra/step4/eks` | 4.4 파일과 **`create-secret.sh  secret-check.sh  verify-secret-policy.json`** |
| 최신 chart | `grep -A1 '^verify:' ../iot-manifests/charts/iot-app/values-eks.yaml` | **`certSource: secretsmanager`** (커밋 `2bb6af8`) |
| 4.4 끝 상태 | `kubectl --context iot-eks get deploy -n iot` | 3개 모두 **`2/2`** |
| 지금 인증서 | `kubectl --context iot-eks get secret -n iot iot-device-cert` | **있음** (4.2에서 만들었다. 4장에서 지운다) |
| 로컬 인증서 파일 | `ls ~/.iot-step3/certs` | **`AmazonRootCA1.pem  device.pem.crt  private.pem.key`** (비밀 값은 여기서 읽는다) |
| verify가 돌고 있지 않은지 | `kubectl --context iot-eks get pods -n iot -l app.kubernetes.io/name=verify` | **`Running` 없음** |
| EC2 개발 클러스터 | `aws ec2 describe-instances --filters Name=tag:Project,Values=step3 --query 'Reservations[].Instances[].State.Name' --output text` | **`stopped stopped stopped`** |

---

## 1. 만드는 것

```txt
 4.4까지                                   4.5
 ~/.iot-step3/certs (WSL)                  ~/.iot-step3/certs (WSL)
   └ create-app-config.sh                    └ create-secret.sh ──▶ Secrets Manager iot/verify-device-cert
       └▶ K8s Secret iot-device-cert                                  {"ca", "cert", "key"} · 키 aws/secretsmanager
            (etcd 안, base64)                                                  ▲ GetSecretValue (이 비밀 하나만)
                │ 볼륨                                                         │ Pod Identity: SA verify → iot-step4-verify-role
 verify Pod ────┘                          verify Pod ┬ init fetch-cert (aws-cli) ── NAT ──┘
   /certs/*.pem (읽기 전용)                           │   └ 메모리 볼륨 /certs 에 파일 3개 (600, uid 10001)
                                                      └ verify (4.3과 같은 이미지 · 같은 경로 /certs/*.pem)
```

| 자원 | 만드는 곳 | 요금 |
| --- | --- | --- |
| Secrets Manager 비밀 `iot/verify-device-cert` | `create-secret.sh` | **월 \$0.40**, API 1만 번에 \$0.05 |
| IAM 역할 `iot-step4-verify-role` · 인라인 정책 `iot-step4-verify` | `create-secret.sh` | 없음 |
| Pod Identity 연결 `iot/verify` | `create-secret.sh` | 없음 |
| init container `fetch-cert` · 메모리 볼륨 | chart (verify Job, 실행할 때만) | 노드 요금 안 |
| 시험 Pod `sm-test-*` | `secret-check.sh` (끝나면 지운다) | 노드 요금 안 |

| 정한 값 | 이유 |
| --- | --- |
| **init container + aws CLI** 로 받는다 | 추가 설치가 없다. 4.2 `pod-identity-test.sh`와 같은 aws-cli 이미지 · 같은 Pod Identity 방식. 다른 방법: **Secrets Store CSI 드라이버(ASCP)** 는 Auto Mode에서 Pod Identity와 함께 쓸 때 실패 사례가 있고 문서가 Auto Mode를 다루지 않는다 / **External Secrets Operator** 는 결국 K8s Secret을 다시 만든다 (etcd에 남는다) |
| 비밀 **하나**, JSON 키 `ca` · `cert` · `key` | 셋은 늘 같이 쓰고 같이 바뀐다. 비밀 하나 = 요금 하나 · 권한 하나 · 한 번에 읽기 |
| 받은 파일은 **메모리 볼륨**(`emptyDir: Memory`) | 개인키가 노드 디스크에 쓰이지 않는다. Pod가 끝나면 없어진다 |
| verify 컨테이너는 **그대로** | 같은 이미지 · 같은 경로(`/certs/*.pem`). 바뀐 것은 파일이 어디서 오는지뿐이다 |
| 정책 = **이 비밀 하나에 `GetSecretValue` 만** | 최소 권한. 다른 비밀 · 목록 보기 · 쓰기는 못 한다. 다른 앱(dashboard-api 등)의 역할에는 권한이 없다 (3장에서 확인) |
| 암호화 키: **AWS 관리 키** `aws/secretsmanager` (기본) | 추가 요금 없음. 고객 관리 KMS 키는 월 \$1 + 키 정책 관리가 필요하다 (이번 범위 밖) |
| 회전(rotation) **안 한다** | IoT 인증서는 AWS IoT에서 새로 발급해야 바뀐다 (비밀만 바꿔서는 안 된다). 바뀌면 `~/.iot-step3/certs` 를 고치고 `create-secret.sh` 다시 → **`바꿈`** |
| Secrets Manager 엔드포인트(인터페이스형) **안 만든다** | 시간당 요금 + 가용 영역마다 ENI. verify 실행 때 한 번 부르므로 NAT로 충분하다 |
| EKS의 K8s Secret은 **지운다** | 두 곳에 있으면 어느 것이 진짜인지 헷갈린다. `create-app-config.sh`는 비밀이 있으면 Secret을 **다시 만들지 않는다** |
| EC2(step3)는 **그대로** (`certSource: secret` 기본) | EC2 개발 클러스터는 Pod Identity가 없다. EC2 렌더링은 4.5 전과 **한 줄도 다르지 않다** |
| 4.9 삭제는 **복구 기간 없이** | 기본은 7 ~ 30일 뒤 삭제(그동안 같은 이름을 못 쓰고 요금도 나간다) → `--force-delete-without-recovery` (7장) |

---

## 2. 비밀 · 역할 · 연결 (`create-secret.sh`)

```bash
bash infra/step4/eks/create-secret.sh
```

**이렇게 보이면 성공** — 비밀 **`만듦`**, 암호화 **`aws/secretsmanager`**, 지문 **3줄**(값은 안 나온다), 역할 **`만듦`**, 정책 **`넣음`**, 연결 **`만듦`**:

```txt
== 1/3 Secrets Manager 비밀 iot/verify-device-cert (값은 /home/<나>/.iot-step3/certs)
만듦      iot/verify-device-cert
ARN       arn:aws:secretsmanager:ap-northeast-2:111122223333:secret:iot/verify-device-cert-AbCdEf
암호화    aws/secretsmanager (AWS 관리 키, 기본)
값 (지문만, 내용은 보이지 않는다)
  ca    AmazonRootCA1.pem  지문 8d4750865ba3  (1188바이트)
  cert  device.pem.crt     지문 49eb73912931  (1224바이트)
  key   private.pem.key    지문 52aa7e268f97  (1675바이트)

== 2/3 역할 iot-step4-verify-role (이 비밀 하나만 GetSecretValue)
만듦      역할 iot-step4-verify-role
넣음      인라인 정책 iot-step4-verify (secretsmanager:GetSecretValue → iot/verify-device-cert)

== 3/3 연결 iot/verify → iot-step4-verify-role
만듦      연결 iot/verify (a-xxxxxxxxxxxxxxxxx)

확인: bash infra/step4/eks/secret-check.sh
```

| 보이는 것 | 뜻 |
| --- | --- |
| ARN 끝 `-AbCdEf` | Secrets Manager가 붙이는 6글자. 같은 이름으로 지웠다 만들면 바뀐다 → 정책은 이 ARN을 그대로 쓴다 (다시 만들면 `create-secret.sh` 다시) |
| `지문` | 값의 sha256 앞 12자리. 3장에서 비밀 쪽 지문과 비교한다. **값 자체는 화면 · 프로세스 목록 · 레포 어디에도 남지 않는다** (권한 600 임시 파일로 넣고 바로 지운다) |
| 다시 실행하면 | **`있음 ... (값이 파일과 같다)`** · 역할 **`있음`** · 연결 **`있음`**. 파일이 바뀌었으면 **`바꿈 ... (새 버전 AWSCURRENT)`** |
| `넣음` 인라인 정책 | 실행할 때마다 다시 넣는다 (내용이 같으면 그대로) |

콘솔 (그림을 남긴다, 계정 ID는 가린다):

| 화면 | 볼 것 |
| --- | --- |
| Secrets Manager > Secrets > `iot/verify-device-cert` | Encryption key **aws/secretsmanager**, Rotation **Disabled**, Tags `Project=step4` |
| 같은 비밀 > Overview | **"Retrieve secret value"는 누르지 않는다** (개인키가 보인다) |
| IAM > Roles > `iot-step4-verify-role` > Permissions | `iot-step4-verify`: `secretsmanager:GetSecretValue` 1개, 자원 1개 |
| EKS > `iot-eks` > Access > Pod Identity associations | **3개**: `sensor-worker` · `dashboard-api` · **`verify`** |

---

## 3. 비밀과 권한 확인 (`secret-check.sh`)

```bash
bash infra/step4/eks/secret-check.sh
```

**이렇게 보이면 성공** — 지문 **`같음` 3줄**, 정책 **`Allow secretsmanager:GetSecretValue`** 1줄, SA `verify` **`성공`**, SA `dashboard-api` **`거부`**, K8s Secret **`아직`**, **`비밀 확인 통과`**:

```txt
== 1/4 비밀 iot/verify-device-cert
  있음 iot/verify-device-cert             버전 1개 · 회전 False · 키 aws/secretsmanager (기본)
  같음     ca = AmazonRootCA1.pem             비밀 8d4750865ba3 · 파일 8d4750865ba3
  같음     cert = device.pem.crt              비밀 49eb73912931 · 파일 49eb73912931
  같음     key = private.pem.key              비밀 52aa7e268f97 · 파일 52aa7e268f97

== 2/4 역할 iot-step4-verify-role 과 연결 iot/verify
  Allow  secretsmanager:GetSecretValue      iot/verify-device-cert-AbCdEf
  있음 연결 iot/verify                  iot-step4-verify-role (a-xxxxxxxxxxxxxxxxx)

== 3/4 Pod → Secrets Manager (VersionId만 받는다)
  Ready     pod/sm-test-verify · pod/sm-test-dashboard-api
  성공 SA verify                          VersionId 3f6c1e2a-8b4d-4c7e-9a10-5d2e7f8b9c01
  거부 SA dashboard-api                   AccessDeniedException (정상: 다른 역할로는 못 읽는다)

== 4/4 K8s Secret iot-device-cert
  아직 secret/iot-device-cert             있음 → runbook 4장에서 지운다

비밀 확인 통과
```

| 보이는 것 | 뜻 |
| --- | --- |
| `같음` 3줄 | Secrets Manager 값 = 4.2 K8s Secret을 만든 파일과 같은 인증서. verify가 4.3과 **같은 인증서**로 접속한다 |
| `버전 1개` | `create-secret.sh` 를 `바꿈`으로 다시 돌리면 늘어난다 (`AWSCURRENT` · `AWSPREVIOUS`) |
| SA `verify` `성공` | init container와 같은 조건(SA `verify`, Pod Identity)에서 읽힌다. 값 대신 **VersionId만** 받아 화면에 값이 나오지 않는다 |
| SA `dashboard-api` `거부` | 같은 클러스터 · 같은 namespace여도 **SA가 다르면 역할이 다르다** → 비밀을 못 읽는다 (Pod Identity는 SA 단위) |
| `아직` | 지금은 K8s Secret도 남아 있다. 4장에서 지운다 |

> 거부 메시지 원문에는 `arn:aws:sts::<계정 ID>:assumed-role/iot-step4-dashboard-api-role/...` 이 나온다 → 그림을 올릴 때 계정 ID를 가린다.

---

## 4. K8s Secret 지우기 (`check-cluster.sh`)

3장이 통과하면 EKS의 K8s Secret을 지운다. 이제 verify는 Secrets Manager에서만 인증서를 받는다.

```bash
kubectl --context iot-eks delete secret -n iot iot-device-cert
bash infra/step4/eks/create-app-config.sh
bash infra/step4/eks/check-cluster.sh
```

**이렇게 보이면 성공** — **`deleted`**, `create-app-config.sh` 가 Secret을 **`안 만듦`**, `check-cluster.sh` 3/5 · 4/5 **모두 `됨`** (`verify 인증서 Secrets Manager`, `secret/iot-device-cert 없음`, `연결 iot/verify iot-step4-verify-role`):

```txt
secret "iot-device-cert" deleted

== 2/3 Secret · ConfigMap (값은 /home/<나>/.iot-step3 에서)
안 만듦    secret/iot-device-cert   (4.5: Secrets Manager iot/verify-device-cert 를 쓴다)
있음      configmap/iot-aws        (ALERT_TOPIC_ARN · SIM_MQTT_HOST)
...

== 3/5 namespace iot 와 chart 밖 설정
됨    namespace iot                  있음
됨    configmap/iot-aws              있음
됨    verify 인증서                  Secrets Manager iot/verify-device-cert (4.5)
됨    secret/iot-device-cert         없음 (4.5)
됨    pvc/verify-results             ebs Bound
됨    키 Secret aws-sensor-worker    없음 (Pod Identity)
됨    키 Secret aws-dashboard-api    없음 (Pod Identity)

== 4/5 Pod Identity
됨    연결 iot/sensor-worker         iot-step4-sensor-worker-role
됨    연결 iot/dashboard-api         iot-step4-dashboard-api-role
됨    연결 iot/verify                iot-step4-verify-role (4.5)
됨    연결 iot/web                   없음 (AWS를 부르지 않는다)
```

| 보이는 것 | 뜻 |
| --- | --- |
| `안 만듦 secret/iot-device-cert` | `create-app-config.sh` 를 다시 돌려도 **지운 Secret이 살아나지 않는다** (비밀이 있으면 건너뛴다). ConfigMap `iot-aws`는 그대로 만든다 (verify의 `SIM_MQTT_HOST`) |
| 3/5 `verify 인증서 Secrets Manager` | 4.5 뒤 기준. K8s Secret이 **남아 있으면** `안 됨 ... 있다 (4.5 뒤에는 지운다)` |
| 4/5 `연결 iot/verify iot-step4-verify-role` | 4.2에서는 `없음`이 맞았다. 4.5부터 verify는 AWS(Secrets Manager)를 부른다. web은 여전히 **없음** |

---

## 5. verify 16/16 (Secrets Manager에서 받은 인증서)

```bash
bash infra/step4/eks/verify-eks.sh
kubectl --context iot-eks get pods -n iot -l app.kubernetes.io/name=verify --sort-by=.metadata.creationTimestamp | tail -n 1
```

**이렇게 보이면 성공** — **`인증서 = Secrets Manager iot/verify-device-cert`**, **`인증서 3개 받음`**, **`결과: 16개 중 16개 통과`**, **`Complete`**:

```txt
== 2/4 verify Job 만들기 (DASHBOARD_API_URL = ALB)
만듦      job.batch/verify-x7k2p
  DASHBOARD_API_URL=http://k8s-iot-iotgw-53a56e6d48-1262713597.ap-northeast-2.elb.amazonaws.com
  인증서 = Secrets Manager iot/verify-device-cert (init container fetch-cert → 메모리 볼륨 /certs)

== 3/4 결과 (노드 · EBS 준비 1 ~ 3분 + 검증 10분 안팎)
  인증서 3개 받음 (Secrets Manager iot/verify-device-cert)
결과 파일: /results/verify-20261125T010203Z.log (노드 i-093a87bcc53ca7a76, uid 10001)
결과: 16개 중 16개 통과
NAME           STATUS
verify-x7k2p   Complete
...
NAME                 READY   STATUS      RESTARTS   AGE
verify-x7k2p-abcde   0/1     Completed   0          12m
```

| 보이는 것 | 뜻 |
| --- | --- |
| `인증서 = Secrets Manager ...` | 렌더링된 Job에 init container `fetch-cert` 가 있다 (values-eks.yaml `certSource: secretsmanager`). `K8s Secret iot-device-cert` 가 나오면 chart가 옛것이다 → 0장 `git -C ../iot-manifests pull` |
| `인증서 3개 받음` | init container가 Pod Identity로 비밀을 받아 `/certs` 에 3개를 썼다. 실패하면 verify는 **시작하지 않는다** (`Init:Error`) |
| `16개 중 16개 통과` | TC의 MQTT 접속(인증서) · API · DynamoDB · 알림 경로가 4.4와 같게 동작한다 = **같은 인증서** |
| `READY 0/1` | init container는 세지 않는다 (verify 1개만). `Completed` 면 된다 |

콘솔 (그림을 남긴다, 계정 ID는 가린다):

| 화면 | 볼 것 |
| --- | --- |
| CloudTrail > Event history > Event name **`GetSecretValue`** | 5장 시각에 1건, User name **`eks-iot-eks-verify-...`**, 역할 **`iot-step4-verify-role`** (3장 `sm-test-verify` 1건도 보인다) |
| Secrets Manager > `iot/verify-device-cert` | Last retrieved 날짜가 오늘 |

> Pod를 다시 보고 싶으면: `kubectl --context iot-eks logs -n iot <verify Pod> -c fetch-cert` → `인증서 3개 받음` 과 `/certs` 파일 3개(`-rw------- 10001 10001`). 값은 나오지 않는다.

---

## 6. step3과 비교

| 항목 | EC2 (step3, 그대로) | EKS (4.4까지) | EKS (4.5) |
| --- | --- | --- | --- |
| 인증서가 있는 곳 | K8s Secret `iot-device-cert` (etcd) | K8s Secret `iot-device-cert` (EKS etcd, AWS가 암호화) | **Secrets Manager** `iot/verify-device-cert` (KMS 암호화) |
| 만드는 곳 | `deploy/kubectl/create-secrets.sh` | `create-app-config.sh` | **`create-secret.sh`** |
| Pod로 들어가는 길 | Secret 볼륨 | Secret 볼륨 | **init container** (Pod Identity) → 메모리 볼륨 |
| 읽을 수 있는 사람 | namespace의 Secret을 볼 수 있는 모든 사람 · 모든 Pod 정의 | 같음 | IAM 역할 **`iot-step4-verify-role` 하나** (SA `verify`) |
| 누가 읽었는지 기록 | 없음 | 없음 (EKS 감사 로그를 켜야) | **CloudTrail `GetSecretValue`** |
| 바꾸기 | Secret 다시 만들기 | 같음 | `create-secret.sh` 다시 → **새 버전** (이전 버전 남음) |
| chart 값 | `certSource: secret` (기본) | 같음 | **`certSource: secretsmanager`** |

---

## 7. 요금

| 자원 | 요금 (서울, 대략) | 4.5 끝 상태 |
| --- | --- | --- |
| Secrets Manager 비밀 | **월 \$0.40** (비밀 1개, 시간 단위로 나눠 낸다) | 1개 |
| Secrets Manager API | 1만 번에 \$0.05 | verify 한 번에 **1번** (거의 0) |
| AWS 관리 키 `aws/secretsmanager` | 없음 | 그대로 |
| IAM 역할 · Pod Identity 연결 | 없음 | 역할 3개 · 연결 3개 |
| 노드 · NAT · ALB · EBS | 4.4와 같음 | 그대로 |
| **합계** | **4.4와 거의 같다 (시간당 약 \$0.45, 비밀 몫은 시간당 약 \$0.0006)** | 4.9에서 청구서로 확인 |

> **4.9에서 지우는 것** (runbook에만 적는다. 지금 실행하지 않는다):<br />
> `aws secretsmanager delete-secret --secret-id iot/verify-device-cert --force-delete-without-recovery`<br />
> 기본 삭제는 **7 ~ 30일 복구 기간** 동안 이름을 다시 못 쓰고 요금도 나간다 → 복구 기간 없이 지운다. 역할 `iot-step4-verify-role` · 연결 `iot/verify` 는 클러스터 · 다른 역할과 같이 지운다.

---

## 8. 문제 해결

| 증상 | 원인 | 해결 |
| --- | --- | --- |
| 2장 `~/.iot-step3/certs/... 가 없다` | step3.5에서 만든 인증서 폴더가 없다 | 4.2 runbook 11장 (step3.5 `create-resources.sh`) |
| 2장 `create-secret` `AccessDeniedException` | WSL의 IAM 사용자에게 Secrets Manager 권한이 없다 | `aws sts get-caller-identity` 로 사용자 확인 → 그 사용자에 `secretsmanager:*` (실습 계정 관리자) |
| 2장 `InvalidRequestException ... scheduled for deletion` | 같은 이름의 비밀을 지운 지 복구 기간이 안 지났다 | `aws secretsmanager restore-secret --secret-id iot/verify-device-cert` 후 다시 (`있음` 또는 `바꿈`) |
| 2장 `연결을 만들지 못했다` | 방금 만든 역할이 아직 퍼지지 않았다 · EKS 권한 | 1분 뒤 다시 (`있음`으로 넘어간다) |
| 3장 1/4 `다름` | 비밀을 만든 뒤 로컬 파일이 바뀌었다 (또는 반대) | 맞는 인증서를 `~/.iot-step3/certs` 에 두고 `create-secret.sh` 다시 → `바꿈` |
| 3장 3/4 SA `verify` `Unable to locate credentials` | 연결 `iot/verify` 가 없다 · Pod를 연결보다 먼저 만들었다 (Pod Identity는 Pod가 생길 때 붙는다) | 2장 3/3 `있음` 확인 후 `secret-check.sh` 다시 (시험 Pod를 새로 만든다) |
| 3장 3/4 SA `verify` `AccessDeniedException` | 정책의 ARN이 지금 비밀과 다르다 (비밀을 지웠다 다시 만듦) | `create-secret.sh` 다시 (정책을 지금 ARN으로 다시 넣는다) |
| 3장 3/4 SA `dashboard-api` **성공** (거부되지 않음) | dashboard-api 역할에 Secrets Manager 권한이 있다 | `aws iam list-role-policies --role-name iot-step4-dashboard-api-role` · 붙은 관리형 정책 확인. step3 정책에는 없어야 한다 |
| 3장 · 5장 시간 초과 · `Could not connect to the endpoint URL` | Pod → NAT → Secrets Manager 길이 막혔다 | 4.4 3장(NAT 경로), `kubectl --context iot-eks get pods -n iot` 의 다른 Pod가 AWS를 부르는지 |
| 4장 `check-cluster.sh` `안 됨 secret/iot-device-cert 있다` | Secret을 안 지웠다 · 옛 `create-app-config.sh` 로 다시 만들었다 | `git pull` 후 4장 다시 |
| 4장 `안 됨 verify 인증서 K8s Secret도 Secrets Manager 비밀도 없다` | 2장 전에 Secret을 지웠다 | 2장부터 |
| 5장 `인증서 = K8s Secret iot-device-cert` · Pod `ContainerCreating` (`secret "iot-device-cert" not found`) | chart가 옛것이다 (4.5 전) | `git -C ../iot-manifests pull` → `grep certSource ../iot-manifests/charts/iot-app/values-eks.yaml`. 남은 Job은 `kubectl --context iot-eks delete job -n iot <이름>` |
| 5장 `init container fetch-cert 실패 (종료 코드 254)` + `AccessDenied` | 3장과 같은 원인 | 3장 다시 |
| 5장 `fetch-cert 실패` + `비밀 ... 에 key 가 없다` | 비밀 JSON 키 이름이 다르다 (콘솔에서 직접 고쳤다) | `create-secret.sh` 다시 (`바꿈`) |
| 5장 verify TC MQTT 접속 실패 (`TLS` · `certificate`) | 비밀의 인증서가 AWS IoT에 등록된 것과 다르다 · 비활성 | 3장 1/4 지문, AWS IoT > Security > Certificates 에서 **Active** 확인 |

> **되돌리기** (EKS를 4.4 방식으로): `aws secretsmanager delete-secret --secret-id iot/verify-device-cert --force-delete-without-recovery` → `create-app-config.sh` (Secret을 다시 만든다) → `verify-eks.sh` 에 `--set verify.certSource=secret` 을 넣어 렌더링. 보통은 필요 없다. EC2는 바뀐 것이 없다.

---

## 9. 결과 요약

| 확인 | 결과 | 장 |
| --- | --- | --- |
| chart | `certSource: secretsmanager` → init container `fetch-cert` · 메모리 볼륨. EC2 렌더링 **그대로** | 1장 |
| 비밀 · 권한 | 비밀 `iot/verify-device-cert` 1개, 역할 `iot-step4-verify-role` (**이 비밀 하나만 `GetSecretValue`**), 연결 `iot/verify` | 2장 |
| 비밀 값 · 권한 확인 | 지문 **`같음` 3개**, SA `verify` **성공** · SA `dashboard-api` **거부** | 3장 |
| K8s Secret | `iot-device-cert` **지움**, 다시 만들지 않는다 | 4장 |
| verify | **`인증서 3개 받음`** → **16개 중 16개 통과** | 5장 |

### 상태 (시작 → 끝)

| 항목 | 시작 (4.4 끝) | 끝 (4.5) |
| --- | --- | --- |
| verify 인증서 | K8s Secret `iot-device-cert` | **Secrets Manager `iot/verify-device-cert`** |
| Pod Identity 연결 | 2개 (sensor-worker · dashboard-api) | **3개** (+ verify) |
| IAM 역할 | 2개 | **3개** (+ `iot-step4-verify-role`) |
| chart | 0.3.1 | **0.4.0** (verify Job만 바뀐다. 앱 release는 **그대로** = verify Job은 release 밖에서 렌더링) |
| 앱 Pod · 노드 · 엔드포인트 · EBS | 4.4 끝 | **그대로** |

### 실제 실행 결과 (11/24)

| 항목 | 결과 |
| --- | --- |
| 실행 날짜 | 2026-11-24 (KST 17시 40분 ~ 18시) |
| 2장 비밀 ARN 끝 6글자 · 연결 ID | `m9r3JG`, 연결 `a-o25slp50ddab2o1l5`, 지문 ca `2c43952ee9e0` · cert `eeacb1b286bb` · key `469e893d1d23` |
| 3장 지문 비교 · SA verify / dashboard-api | 지문 **같음 3개**, SA verify **성공** (VersionId `38796d64-...`), SA dashboard-api **AccessDeniedException** → 통과 |
| 4장 `check-cluster.sh` 3/5 · 4/5 | `create-app-config.sh` Secret **안 만듦**, 3/5 verify 인증서 Secrets Manager · Secret 없음, 4/5 연결 `iot/verify → iot-step4-verify-role` → **4.2 확인 통과** |
| 5장 verify 결과 · 노드 · 결과 파일 | **인증서 3개 받음 → 16개 중 16개 통과** (`verify-kmt2p`, 약 3분 30초), 노드 `i-093a87bcc53ca7a76`(2b), `verify-20261124T084632Z.log` |
| 5장 CloudTrail `GetSecretValue` 건수 · User name | 4건: 17:44:18 내 IAM 사용자(secret-check 지문), 17:44:28 · 17:44:30 `eks-iot-eks-sm-test-...`(성공 · 거부), 17:46:31 `eks-iot-eks-verify-...`(init container) |
| 7장 시간당 자원 (`status.sh`) | 4.5에서 늘어난 자원은 비밀 1개 (월 약 \$0.40). 노드 · EBS · NAT · ALB는 4.4와 같다 |

다음 단계: **4.6 가용 영역 분산** — Pod를 가용 영역 2개에 나눠 두고, 노드 하나가 빠져도 요청 실패 0인지 확인한다.
