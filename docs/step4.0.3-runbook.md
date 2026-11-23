# step4.0.3 따라 하기: EC2 클러스터 → ECR pull

4.0.2에서 ECR에 올린 이미지를 **EC2 kubeadm 클러스터(개발 · 테스트)가 받을 수 있게** 한다. 지금 노드에는 IAM 역할이 없어서 비공개 ECR에서 이미지를 못 받는다. **worker에 ECR 읽기 전용 역할**을 붙이고, kubelet에 **`ecr-credential-provider` 플러그인**을 설치해 kubelet이 pull할 때마다 알아서 ECR 토큰을 받게 한다. 앱 배포(chart)는 바꾸지 않는다 (4.0.4).

| 이번에 하는 것 | 결과 |
| --- | --- |
| 설치 전 테스트 Pod | ECR 이미지 pull **실패** (`401 Unauthorized` 등) — 왜 필요한지 먼저 본다 |
| `create-node-role.sh` | IAM 역할 `iot-step4-node-ecr-role` (ECR 토큰 + `iot-*` pull만) → **worker1 · worker2**에 붙임 |
| `setup-ecr-pull.sh` | worker kubelet에 플러그인 `v1.36.2` 설치 (체크섬 확인) · 설정 · kubelet 다시 시작 |
| 설치 후 테스트 Pod | worker1 · worker2 모두 **`Running`**, `Successfully pulled image` |
| 3.11 다시 확인 | 노드에 역할이 생겨도 **앱 Pod는 그 역할에 닿지 못한다** (IMDS v2 응답 없음, SDK 자격 증명 없음) |
| 다시 켜도 그대로 | 정지 → 기동 뒤에도 pull 됨 |

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. 명령은 **모두 WSL**에서 실행한다 (노드 작업은 스크립트가 `ssh`로 한다).
- 상자마다 **"이렇게 보이면 성공"** 출력이 있다. 다르면 10. 문제 해결에서 같은 증상을 찾는다.
- **클러스터를 켠다** (EC2 시간당 요금). 끝나면 9장에서 `stop-step.sh`로 정지한다.

> **실제 결과 (11/23):** 모든 확인을 통과했다. 실행 중 테스트 스크립트 버그 2개(태그가 `None`, 옛 Pod 이벤트 표시)와 4장 표 IMDS 칸 표시 버그를 고쳤다 (10장). 1장 실패는 설치 뒤라 **역할 · 플러그인이 없는 cp**에서 확인했고, 문구는 `401` 대신 **`no basic auth credentials`**였다. 아래 출력은 실제 값으로 고쳤다.<br />
> 계정 ID(`111122223333`) · 인스턴스 ID · Pod 이름 · 시각 · pull 시간은 내 화면과 다르다. **굵은 글자**가 같으면 성공이다.<br />
> 화면 그림을 노션에 올릴 때 **계정 ID는 가린다.** 노드 공인 IP는 보여도 된다.

---

## 목차

- 0. 시작 전에
- 1. 지금은 왜 못 받는지 (노드 역할 없음)
- 2. 받는 방식 (노드 IAM 역할 + `ecr-credential-provider`)
- 3. 노드 IAM 역할 만들기 · 붙이기
- 4. `ecr-credential-provider` 설치 · kubelet 설정
- 5. 테스트 Pod로 pull 확인
- 6. Pod에서 노드 역할에 닿지 않는지 (3.11 다시 확인)
- 7. 다시 켜도 그대로인지 (정지 · 기동)
- 8. 요금
- 9. 단계를 마칠 때: 요금 멈추기
- 10. 문제 해결
- 11. 결과 요약

---

## 0. 시작 전에

클러스터를 켠다 (3.x와 같다):

```bash
cd ~/iot-cloud/iot-app
git pull
bash infra/step3/ec2/start-cluster.sh
```

1 ~ 2분 뒤:

| 항목 | 확인 (WSL) | 이렇게 나오면 됨 |
| --- | --- | --- |
| 노드 | `ssh cp kubectl get nodes` | 3대 **`Ready`** |
| 앱 | `ssh cp kubectl get pods -n iot` | 앱 3개 × 2 **`Running`** (3.14 상태, 이미지는 아직 Docker Hub) |
| 최신 코드 | `ls infra/step4/node` | `create-node-role.sh  credential-provider-config.yaml  delete-node-role.sh  ec2-trust.json  ecr-pull-test.sh  env.sh  install-ecr-provider.sh  node-ecr-policy.json  setup-ecr-pull.sh` |
| ECR 이미지 (4.0.2) | `aws ecr describe-images --repository-name iot-web --query 'imageDetails[].imageTags[0]' --output text` | **`eeb9afa`** |
| 로컬 설정이 꺼져 있는지 | `echo "${AWS_ENDPOINT_URL:-비어 있음}"` | **`비어 있음`** |

> `ssh cp`가 안 되면 `start-cluster.sh`가 `~/.iot-step3/ssh_config`를 새 공인 IP로 다시 썼는지 본다 (3.0).

---

## 1. 지금은 왜 못 받는지 (노드 역할 없음)

설치 전에 worker1에 ECR 이미지로 테스트 Pod를 띄워 본다 (이미 3 · 4장을 했다면 역할 · 플러그인이 없는 **cp**로 본다):

```bash
bash infra/step4/node/ecr-pull-test.sh worker1    # 또는 cp
```

**이렇게 보이면 성공** — pull이 **실패**한다 (`ErrImagePull` 또는 `ImagePullBackOff`, 메시지 끝에 **`authorization failed`** · **`no basic auth credentials`** 또는 `401 Unauthorized`). 실제(11/23, cp):

```txt
== cp 에서 pull: 111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-web:eeb9afa
상태: Pending ErrImagePull
Failed   Failed to pull image "111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-web:eeb9afa":  ... ": failed to resolve image: pull access denied, repository does not exist or may require authorization: authorization failed: no basic auth credentials
(테스트 Pod 지움)
```

| 왜 | 설명 |
| --- | --- |
| ECR은 비공개 | Docker Hub `goungbast251/*`는 공개라 누구나 받았다. ECR은 **IAM 자격으로 받은 토큰**이 있어야 한다 |
| 노드에 자격이 없다 | 3.0에서 EC2에 **IAM 역할을 붙이지 않았다** (앱 Pod의 AWS 권한은 Secret 키로만) |
| containerd는 토큰을 모른다 | WSL의 `docker login`(4.0.2)은 WSL에만 남는다. 노드의 containerd는 따로 받아야 한다 |

> 메시지 문구는 containerd 버전에 따라 조금 다를 수 있다. **pull이 실패하고 원인이 인증(401 · authorization)**이면 된다.<br />
> 주소 끝이 **`:None`**이면 스크립트가 태그를 못 찾은 것이다 (11/23 고침, 10장). 이미 3 · 4장을 했다면 **역할 · 플러그인이 없는 cp**로 같은 실패를 볼 수 있다: `bash infra/step4/node/ecr-pull-test.sh cp`

---

## 2. 받는 방식 (노드 IAM 역할 + `ecr-credential-provider`)

```txt
 kubelet: "이 이미지 받아"  ── 주소가 *.dkr.ecr.*.amazonaws.com 이면 ──▶ ecr-credential-provider (플러그인 실행)
                                                                          │ ① IMDS(노드 안, 홉 1)에서 노드 역할 임시 자격 증명
                                                                          │ ② ecr:GetAuthorizationToken → 12시간 토큰
   containerd ◀── 사용자 AWS / 토큰 ───────────────────────────────────────┘
   └─ ECR에서 pull (ecr:BatchGetImage · GetDownloadUrlForLayer, iot-* 만)       kubelet이 토큰을 12시간 기억
```

| 방식 | 장점 | 단점 | 고름 |
| --- | --- | --- | --- |
| **A. 노드 IAM 역할 + kubelet 플러그인** | 토큰 **자동 갱신**, 정지 · 기동해도 그대로, **EKS 노드와 같은 방식** | 노드에 역할이 생긴다 → Pod가 닿지 않는지 확인 필요 (6장) | **고름 (4.0 결정)** |
| B. `imagePullSecret`에 ECR 토큰 | 노드는 그대로 | 토큰이 **12시간 뒤 만료** → 기동할 때마다 다시 넣어야 함 | |

### 2.1 노드 역할 권한: pull 3가지 + 토큰만

`infra/step4/node/node-ecr-policy.json`:

| 허용 | 대상 | 뜻 |
| --- | --- | --- |
| `ecr:GetAuthorizationToken` | `*` | ECR 로그인 토큰 (리소스를 지정할 수 없는 호출) |
| `ecr:BatchGetImage` · `GetDownloadUrlForLayer` · `BatchCheckLayerAvailability` | **`repository/iot-*`** 만 | 이미지 받기 |

- **push · 지우기 · 다른 AWS 서비스는 없다.** AWS 관리형 `AmazonEC2ContainerRegistryReadOnly`보다 좁다 (그건 모든 리포지토리 읽기 · 목록 · 스캔 결과까지 허용).
- 역할은 **EC2만 맡을 수 있다** (`ec2-trust.json`).

### 2.2 어느 노드에: worker만

| 노드 | 역할 | 이유 |
| --- | --- | --- |
| cp | **없음** (그대로) | taint로 앱 Pod가 안 뜬다. Control Plane 이미지는 `registry.k8s.io`(공개) |
| worker1 · worker2 | **`iot-step4-node-ecr-role`** | 앱 · verify Pod가 여기서 ECR 이미지를 받는다 |

### 2.3 플러그인: `ecr-credential-provider` `v1.36.2`

| 항목 | 값 | 이유 |
| --- | --- | --- |
| 출처 | `artifacts.k8s.io/binaries/cloud-provider-aws/v1.36.2/linux/amd64/` (Kubernetes 공식 배포) | kubernetes/cloud-provider-aws 프로젝트 |
| 버전 | **`v1.36.2`** | kubelet `1.36.5`와 같은 minor (11/23 기준 1.36 중 받을 수 있는 버전) |
| 확인 | 같은 주소의 **`.sha256`과 비교**, 다르면 설치하지 않음 | 받는 중 깨지거나 바뀐 파일 차단 |
| 위치 | `/usr/local/libexec/kubelet-credential-providers/ecr-credential-provider` | 파일 이름 = 설정의 `name` |
| 설정 | `/etc/kubernetes/credential-provider-config.yaml` (`matchImages: *.dkr.ecr.*.amazonaws.com`, 캐시 12시간) | **ECR 주소일 때만** 실행. Docker Hub 등은 그대로 |
| kubelet | `/etc/sysconfig/kubelet`의 `KUBELET_EXTRA_ARGS`에 `--image-credential-provider-config` · `--image-credential-provider-bin-dir` **덧붙임** | 3.1의 `--node-ip`는 그대로 |

> kubelet을 다시 시작해도 **돌고 있는 Pod는 멈추지 않는다** (컨테이너는 containerd가 돌린다). 다시 시작 뒤 kubelet이 안 뜨면 스크립트가 **플래그를 원래대로 되돌린다**.

---

## 3. 노드 IAM 역할 만들기 · 붙이기

```bash
bash infra/step4/node/create-node-role.sh
```

**이렇게 보이면 성공** — 역할 · 정책 · 프로필 **만듦**, **worker1 · worker2 붙임**, cp **없음**:

```txt
계정 111122223333 · 리전 ap-northeast-2

== 1/3 IAM 역할 iot-step4-node-ecr-role (EC2만 맡을 수 있음) + 정책 iot-step4-node-ecr-pull (ECR 토큰 · iot-* pull만)
만듦      iot-step4-node-ecr-role
넣음      iot-step4-node-ecr-pull → arn:aws:ecr:ap-northeast-2:111122223333:repository/iot-*

== 2/3 인스턴스 프로필 iot-step4-node-ecr-role (EC2에 역할을 붙이는 껍데기)
만듦      iot-step4-node-ecr-role
역할 넣음 iot-step4-node-ecr-role → 프로필

== 3/3 worker에 붙이기 (worker1 worker2)
프로필 전파 대기 중 (1/12)
붙임      worker1 (i-0aaaaaaaaaaaaaaa1)
붙임      worker2 (i-0aaaaaaaaaaaaaaa2)

== 결과 (노드별 IAM 역할)
cp       i-0aaaaaaaaaaaaaaa0  없음
worker1  i-0aaaaaaaaaaaaaaa1  iot-step4-node-ecr-role
worker2  i-0aaaaaaaaaaaaaaa2  iot-step4-node-ecr-role

== 완료
다음: 안내서 4장 (setup-ecr-pull.sh 로 worker kubelet에 플러그인 설치)
```

- `프로필 전파 대기 중`은 0 ~ 몇 줄 나온다. 방금 만든 프로필을 EC2가 알아보기까지 몇 초 걸린다.
- 다시 실행하면 `있음`만 나오고 바뀌는 것이 없다 (정책은 다시 넣는다).
- 인스턴스를 **다시 만들지 않고** 붙인다 (`associate-iam-instance-profile`). 노드가 켜져 있어도 꺼져 있어도 된다.

| 스크립트 단계 | 명령 |
| --- | --- |
| 역할 | `aws iam create-role --assume-role-policy-document file://ec2-trust.json` · `put-role-policy` |
| 프로필 | `aws iam create-instance-profile` · `add-role-to-instance-profile` |
| 붙이기 | `aws ec2 associate-iam-instance-profile --iam-instance-profile Name=iot-step4-node-ecr-role` |

---

## 4. `ecr-credential-provider` 설치 · kubelet 설정

```bash
bash infra/step4/node/setup-ecr-pull.sh
```

**이렇게 보이면 성공** — worker마다 **`sha256 일치`** · **`덧붙임`** · **`kubelet active`**, 마지막 표에서 worker 2대 **`있음 iot-step4-node-ecr-role`**, cp **`없음 없음`**:

```txt
== worker1: ecr-credential-provider v1.36.2 설치
[1/4] 플러그인 v1.36.2 받기 · 체크섬 확인
sha256 일치 244b38319eaea0cf... → /usr/local/libexec/kubelet-credential-providers/ecr-credential-provider
[2/4] 플러그인 설정 → /etc/kubernetes/credential-provider-config.yaml
  - name: ecr-credential-provider
  - "*.dkr.ecr.*.amazonaws.com"
[3/4] kubelet 플래그 → /etc/sysconfig/kubelet
덧붙임
  KUBELET_EXTRA_ARGS=--node-ip=192.168.56.11 --image-credential-provider-config=/etc/kubernetes/credential-provider-config.yaml --image-credential-provider-bin-dir=/usr/local/libexec/kubelet-credential-providers
[4/4] kubelet 다시 시작
kubelet active

== worker2: ecr-credential-provider v1.36.2 설치
... (worker1과 같음, --node-ip=192.168.56.12)
kubelet active

== 확인: 노드별 kubelet 플래그 · IMDS에서 보이는 IAM 역할 (노드 자신이 보는 것)
NODE     KUBELET 플래그                 IAM 역할 (IMDS)
cp       없음                           없음
worker1  있음                           iot-step4-node-ecr-role
worker2  있음                           iot-step4-node-ecr-role

== 완료
다음: 안내서 5장 (ecr-pull-test.sh 로 테스트 Pod pull)
```

| 보이는 것 | 뜻 |
| --- | --- |
| `sha256 일치 244b3831...` | 받은 바이너리가 공개된 체크섬과 같다 |
| `KUBELET 플래그 있음` | 지금 돌고 있는 kubelet 프로세스에 플래그가 들어갔다 (파일만 바뀐 것이 아님) |
| `IAM 역할 (IMDS)` | **노드 자신**(호스트)은 IMDS에서 역할을 본다 → 플러그인이 이것으로 토큰을 받는다 |

노드도 그대로인지 본다:

```bash
ssh cp kubectl get nodes
```

**이렇게 보이면 성공** — 3대 **`Ready`** (kubelet 다시 시작 뒤에도).

---

## 5. 테스트 Pod로 pull 확인

1장과 같은 테스트를 worker 2대에서 한다:

```bash
bash infra/step4/node/ecr-pull-test.sh worker1
bash infra/step4/node/ecr-pull-test.sh worker2
```

**이렇게 보이면 성공** — 두 노드 모두 **`Running`**, 이벤트 **`Pulled  Successfully pulled image`**. 실제(11/23):

```txt
== worker1 에서 pull: 111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-web:eeb9afa
상태: Running
Pulled   Successfully pulled image "111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-web:eeb9afa" in 101ms (101ms including waiting). Image size: 5531367 bytes.
(테스트 Pod 지움)
== worker2 에서 pull: 111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-web:eeb9afa
상태: Running
Pulled   Successfully pulled image "111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-web:eeb9afa" in 105ms (105ms including waiting). Image size: 5531367 bytes.
(테스트 Pod 지움)
```

> 0.1초로 빠른 것은 레이어가 이미 노드에 있어서다. 그래도 `Always`라 매번 **ECR에 인증해 manifest를 확인**한다 — 같은 테스트가 역할 · 플러그인 없는 cp에서는 인증 실패였다 (1장).

| 확인 | 왜 |
| --- | --- |
| 1장 **실패** → 5장 **성공** | 바뀐 것은 노드 역할 + 플러그인뿐이다 → 이 둘이 pull을 가능하게 했다 |
| `imagePullPolicy: Always` | 노드에 이미 있는 이미지를 쓰지 않고 **매번 ECR에서** 받는다 (캐시로 성공한 것이 아님) |
| Pod를 지움 | `default` 네임스페이스에 남기지 않는다 (`KEEP=1`로 남길 수 있다) |
| 앱 Pod(`iot`) | 그대로 Docker Hub 이미지로 돈다 (4.0.4에서 ECR로 바꿈) |

---

## 6. Pod에서 노드 역할에 닿지 않는지 (3.11 다시 확인)

노드에 역할이 생겼다. **앱 Pod가 이 역할을 쓸 수 있으면** 앱 키(Secret)보다 넓은 권한(ECR pull)을 얻는 셈이다. 3.11의 도구로 그대로 다시 잰다:

```bash
bash infra/step3/check/sa-check.sh -a "dashboard-api sensor-worker" step4.0.3
```

**이렇게 보이면 성공** — 두 앱 모두 **3.11과 같다**: IMDS v1 **`401 거부`**, v2 토큰 **`응답 없음`**, SDK 자격 증명(키 뺌) **`없음`**:

```txt
sa-check (step4.0.3)  2026-11-23 ..:..:..
== dashboard-api
  Pod: dashboard-api-xxxxxxxxxx-xxxxx (worker1)
  SA: dashboard-api
  토큰 자동 마운트 설정: Pod false · SA false
  토큰 볼륨: 없음
  토큰 폴더: 없음
  IMDS v1 GET: 401 거부 (토큰 필요 = IMDSv2만)
  IMDS v2 토큰 PUT: 응답 없음 (2초)
  앱 키 (Secret): 있음
  SDK 자격 증명 (키 뺌): 없음
== sensor-worker
  ... (같음)
  IMDS v2 토큰 PUT: 응답 없음 (2초)
  SDK 자격 증명 (키 뺌): 없음
(결과 파일 /tmp/sa-step4.0.3.txt)
```

| 구분 | 노드(호스트) | 앱 Pod |
| --- | --- | --- |
| IMDS v2 토큰 | 받는다 (4장 표: 역할 이름이 보임) | **못 받는다** — 응답이 Pod 네트워크까지 **한 칸 더** 가야 하는데 홉 제한이 1 (3.0 설정) |
| 노드 역할 자격 증명 | 플러그인이 씀 | **없음** (SDK가 찾지 못함) |

- `SDK 자격 증명 (키 뺌): iam-role (찾음!)`이 나오면 **멈추고** 10장을 본다 (홉 제한이 1이 아닌 것).
- **예외: 호스트 네트워크를 쓰는 Pod**는 노드와 같은 위치라 IMDS에 닿는다. 어떤 것들인지 본다:

```bash
ssh cp kubectl get pods -A -o custom-columns=NS:.metadata.namespace,POD:.metadata.name,NODE:.spec.nodeName,HOSTNET:.spec.hostNetwork --no-headers | awk '$4=="true" && $3 ~ /worker/'
```

**이렇게 보이면 성공** — worker에는 **`kube-system`의 시스템 Pod만** (`calico-node` · `kube-proxy`), **`iot` 네임스페이스 없음**:

```txt
kube-system   calico-node-xxxxx   worker1   true
kube-system   calico-node-yyyyy   worker2   true
kube-system   kube-proxy-xxxxx    worker1   true
kube-system   kube-proxy-yyyyy    worker2   true
```

> 이 Pod들은 클러스터 구성 요소라 원래 노드 권한으로 돈다. 앱 Pod는 `hostNetwork`를 쓰지 않는다 (chart에 없음).

---

## 7. 다시 켜도 그대로인지 (정지 · 기동)

역할(EC2 설정)과 플러그인 · 플래그(노드 디스크)는 정지해도 남아야 한다:

```bash
bash infra/step3/stop-step.sh
bash infra/step3/ec2/start-cluster.sh
```

1 ~ 2분 뒤 노드 3대 `Ready`를 보고:

```bash
ssh cp kubectl get nodes
bash infra/step4/node/ecr-pull-test.sh worker2
```

**이렇게 보이면 성공** — 3대 **`Ready`**, worker2 **`Running`** · **`Successfully pulled image`** (5장과 같다). 실제(11/23): 3대 `Ready` (v1.36.5), worker2 `Running` · 123ms.

---

## 8. 요금

| 항목 | 요금 |
| --- | --- |
| IAM 역할 · 정책 · 인스턴스 프로필 | 없음 |
| `ecr-credential-provider` · `GetAuthorizationToken` | 없음 |
| 노드가 ECR에서 pull (같은 리전 EC2) | 데이터 전송 요금 없음 |
| **EC2 3대 (켜 둔 동안)** | 시간당 요금 (3.x와 같다) → 9장에서 정지 |
| EBS 90GB | 정지해도 과금 (3.x와 같다) |

---

## 9. 단계를 마칠 때: 요금 멈추기

```bash
bash infra/step3/stop-step.sh
```

**이렇게 보이면 성공** — 끝에 **`시간당 요금 없음`** (3.x와 같다).

> 역할 · 플러그인은 **지우지 않는다.** 4.0.4에서 앱을 ECR 이미지로 바꿀 때 그대로 쓴다. 되돌려야 할 때만 `delete-node-role.sh` (worker에서 역할을 떼고 역할 · 프로필을 지운다, `delete` 입력).

---

## 10. 문제 해결

| 증상 | 원인 | 해결 |
| --- | --- | --- |
| 3장 `다른 프로필(...)이 붙어 있다` | worker에 이미 다른 인스턴스 프로필 | 콘솔 · `describe-iam-instance-profile-associations`로 확인 후 떼고 다시 실행 |
| 3장 `붙이기 실패 (프로필 전파 대기 60초 초과)` | 프로필 전파가 늦음 | 1분 뒤 다시 실행 (있는 것은 건너뜀) |
| 4장 `체크섬이 다르다` | 받는 중 깨짐 · 주소 문제 | 다시 실행. 계속 다르면 멈추고 알린다 (설치하지 않았다) |
| 4장 `curl: (22) ... 404` | 그 버전 파일이 없음 | `ECP_VERSION=v1.35.3 bash infra/step4/node/setup-ecr-pull.sh` 처럼 다른 버전 (같은 minor가 가장 좋다) |
| 4장 `kubelet이 뜨지 않는다 → 플래그를 되돌리고` | kubelet이 플래그 · 설정을 거부 | 출력된 `journalctl` 줄을 본다. 노드는 원래 플래그로 돌아갔다 |
| 4장 표 `IAM 역할 (IMDS) 없음` (worker) | 3장을 안 함 · 붙이기 직후 | 3장 결과 확인, 10초 뒤 다시 |
| 5장 여전히 `401 Unauthorized` | 플래그가 프로세스에 없음 · 역할 없음 | 4장 마지막 표에서 그 worker가 `있음 iot-step4-node-ecr-role`인지 |
| 5장 `403 ... not authorized to perform: ecr:BatchGetImage` | 정책 대상이 다름 (리포지토리 이름 · 계정 · 리전) | `aws iam get-role-policy --role-name iot-step4-node-ecr-role --policy-name iot-step4-node-ecr-pull` |
| 1 · 5장 주소가 `iot-web:None`, `pull access denied` · `NotFound` | (11/23 고침 전) 태그 없는 이미지가 가장 최근이라 태그를 못 찾음 (4.0.2 6장 거절 시험이 남긴 것, 자동 삭제 규칙이 1일 뒤 지움) | `git pull` 후 다시 실행 (태그 있는 이미지 중 최근 것을 고른다). 또는 `TAG=eeb9afa bash infra/step4/node/ecr-pull-test.sh worker1` |
| 4장 표 IMDS 칸에 `"http://www.w3.org/...dtd">` | (11/23 고침 전) 404 HTML을 역할 이름으로 잘못 보여 줌 · 역할을 붙인 직후라 아직 안 보임 | `git pull` 후 `setup-ecr-pull.sh` 다시 실행 (다시 실행해도 된다, 역할이 보일 때까지 30초 기다린다) |
| 5장 `상태:`가 빈칸 · `Pending`만 | 60초 안에 결정이 안 남 | `KEEP=1`로 다시 실행 후 `ssh cp kubectl describe pod -n default ecr-test-worker1` |
| 6장 `SDK 자격 증명 (키 뺌): iam-role (찾음!)` | **홉 제한이 1이 아님** → Pod가 노드 역할을 씀 | 즉시 멈춤. `aws ec2 describe-instances --query 'Reservations[].Instances[].MetadataOptions'`로 `HttpPutResponseHopLimit` 확인, 1로 `modify-instance-metadata-options` |
| `ssh: Could not resolve hostname cp` | 기동 뒤 ssh_config 안 바뀜 | `bash infra/step3/ec2/start-cluster.sh` 다시 (노드 표 · ssh_config를 다시 쓴다) |

---

## 11. 결과 요약

| 확인 | 결과 | 장 |
| --- | --- | --- |
| 설치 전 | ECR pull **실패** (`authorization failed: no basic auth credentials`, cp에서 확인) | 1장 |
| 노드 역할 | `iot-step4-node-ecr-role` (토큰 + `iot-*` pull 3가지), **worker 2대만** | 3장 |
| 플러그인 | `v1.36.2` **체크섬 일치**, 플래그 덧붙임, kubelet `active`, 노드 `Ready` | 4장 |
| 설치 후 | worker1 · worker2 **`Running`**, `Successfully pulled image` (`Always`) | 5장 |
| Pod → 노드 역할 | **못 씀** (IMDS v2 응답 없음, SDK 없음), 호스트 네트워크는 시스템 Pod만 | 6장 |
| 정지 · 기동 | 그대로 pull 됨 | 7장 |
| 요금 | `stop-step.sh` → 시간당 없음 | 9장 |

### 상태 (시작 → 끝)

| 항목 | 시작 (4.0.2 끝) | 끝 (4.0.3) |
| --- | --- | --- |
| worker IAM 역할 | 없음 | **`iot-step4-node-ecr-role`** (ECR pull만) |
| cp IAM 역할 | 없음 | 없음 |
| worker kubelet | 플래그 `--node-ip`만 | + **`ecr-credential-provider`** (ECR 주소만) |
| 앱 Pod | Docker Hub 이미지 | 변화 없음 (4.0.4에서 ECR로) |
| 앱 Pod의 AWS 권한 | 앱 키(Secret)만 | **변화 없음** (노드 역할에 닿지 못함) |
| 클러스터 | 정지 | 정지 (9장) |

### 실제 실행 결과 (11/23)

| 항목 | 결과 |
| --- | --- |
| 실행 날짜 | 2026-11-23 |
| 1장 실패 메시지 (cp) | `ErrImagePull` — `pull access denied ... authorization failed: no basic auth credentials` |
| 3장 프로필 전파 대기 | 1번 (5초) 뒤 worker1 · worker2 붙임, cp 없음 |
| 4장 sha256 · kubelet | `244b38319eaea0cf...` 일치, worker 2대 `kubelet active`, 노드 3대 `Ready` (v1.36.5), 표: cp `없음 없음` · worker `있음 iot-step4-node-ecr-role` |
| 5장 pull 시간 | worker1 101ms · worker2 105ms (`Running`, 5531367 bytes) |
| 6장 IMDS · SDK | dashboard-api(worker2) · sensor-worker(worker1) 모두 v1 `401 거부` · v2 `응답 없음` · SDK `없음` → **3.11과 같음** |
| 6장 호스트 네트워크 Pod | worker에 `kube-system`의 `calico-node` 2 · `kube-proxy` 2 뿐 |
| 7장 기동 뒤 pull | 3대 `Ready`, worker2 `Running` · 123ms |
| 고친 것 | `ecr-pull-test.sh` 태그 `None` · 옛 이벤트 표시, `setup-ecr-pull.sh` IMDS 칸 (커밋 `c18ff19` · `8cfaf2b`) |

다음 단계: **4.0.4 chart를 ECR 이미지로 배포** (`values.yaml`의 `image.registry` · `image.tag` · `verify.tag`를 ECR · `eeb9afa`로, `helm upgrade` 중 `probe-loop.sh` 실패 0, verify 16/16).
