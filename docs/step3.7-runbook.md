# step3.7 따라 하기: 스토리지와 검증 결과 보관 (local-path · PVC verify-results)

3.6의 verify Job은 결과를 **Pod 로그로만** 남겼다. 로그는 Job이 지워지면(하루 뒤 자동, `ttlSecondsAfterFinished`) 사라진다. 이번 단계는 클러스터에 **스토리지 플러그인(local-path)** 을 넣고, verify 결과를 **PVC `verify-results`에 파일로** 쌓는다.

| 이번에 하는 것 | 결과 |
| --- | --- |
| local-path-provisioner v0.0.37 설치 | StorageClass `local-path` (WaitForFirstConsumer) |
| PVC `verify-results` 만들기 | **`Pending`** 그대로 (쓰는 Pod가 생길 때까지 기다림) |
| verify Job 1회째 | 그때 PV가 생겨 **`Bound`**, 결과 파일 1개 |
| PV · 노드 폴더 확인 | PV가 **한 노드에 고정**(nodeAffinity), 폴더 `0777`, 파일 주인 UID **10001** |
| verify Job 2회째 | **같은 노드**에 놓이고 결과 파일 **2개** |
| 확인 실습: 그 노드를 cordon | 새 Job이 `Pending` (`didn't match PersistentVolume's node affinity`) → 되돌림 |

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. **모두 WSL**에서 실행한다 (`ssh cp` · `ssh worker1` 처럼 노드로 보낸다).
- 상자마다 **"이렇게 보이면 성공"** 출력이 있다. 다르면 11. 문제 해결에서 같은 증상을 찾는다.
- 새 AWS 리소스는 없다. verify를 두 번 돌리므로 **알림 메일이 두 번 묶음으로** 온다 (정상).

> **이 문서의 출력은 아직 실제 결과가 아니다.** YAML 구문과 Job의 셸 부분(파일 쓰기 · 종료 코드 · 못 쓸 때 3으로 끝남)은 UID 10001로 따로 돌려 확인했다. 실제 클러스터에서 실행한 뒤 화면 그림과 함께 바꿔 넣는다.<br />
> PV 이름(`pvc-1a2b...`) · 노드(`worker1`/`worker2`) · 시각은 내 화면과 다르다. **굵은 글자**가 같으면 성공이다.<br />
> 화면 그림을 노션에 올릴 때 알림 메일의 **이메일 주소 · 계정 ID는 가린다.**

---

## 목차

- 0. 시작 전에
- 1. 왜 하나 (Pod 로그 → PVC 파일)
- 2. local-path와 PVC 설계
- 3. local-path 설치
- 4. PVC 만들기: 바인딩 지연 관찰
- 5. verify Job 1회째: 바인딩 · 결과 파일
- 6. PV · 노드 폴더 확인 (nodeAffinity · 권한)
- 7. verify Job 2회째: 같은 노드 · 파일 2개
- 8. 확인 실습: 그 노드를 cordon → Pending
- 9. 결과 파일 꺼내 보기
- 10. 끄고 켤 때 · 다음 단계로 넘기는 것
- 11. 문제 해결
- 12. 결과 요약

---

## 0. 시작 전에

| 항목 | 확인 (WSL) | 이렇게 나오면 됨 |
| --- | --- | --- |
| 클러스터 켜기 | `cd ~/iot-cloud/iot-app && bash infra/step3/ec2/start-cluster.sh` | 노드 표가 나오고 3대 `running` (3.6 끝에 `stop-step.sh`로 껐으므로) |
| 3.6 완료 | `ssh cp kubectl get pods -n iot` | 앱 3개 **`Running`** `1/1` |
| 최신 코드 | `cd ~/iot-cloud/iot-app && git pull && ls infra/step3/node deploy/kubectl` | `local-path-storage.yaml` · `pvc-verify-results.yaml` 있음 |
| 노드 SSH | `for n in worker1 worker2; do ssh $n hostname; done` | `worker1` · `worker2` (3.0 `ssh_config`) |
| 스토리지 없음 | `ssh cp 'kubectl get storageclass,pv'` | `No resources found` |
| simulator 꺼짐 | `pgrep -f 'python -m sim' >/dev/null && echo 켜짐 \|\| echo 꺼짐` | **`꺼짐`** (3.6부터 확인할 때만 켠다. 이번 단계는 켤 일이 없다) |

---

## 1. 왜 하나 (Pod 로그 → PVC 파일)

| | 3.6 (지금) | 3.7 (끝) |
| --- | --- | --- |
| 결과가 남는 곳 | Pod 로그 (`kubectl logs`) | + **노드 디스크의 PVC 폴더** (`verify-<시각>.log`) |
| 얼마나 | Job이 지워질 때까지 (하루) | **PVC를 지울 때까지** (Job · 앱 · chart를 지워도 남음) |
| 여러 번 실행 | 매번 새 Job, 이전 로그는 따로 찾아야 | 한 폴더에 실행마다 파일 하나씩 쌓임 |

```txt
PVC verify-results (신청서: local-path, 1Gi, RWO)
   │  첫 Pod가 놓일 때 (WaitForFirstConsumer)
   ▼
local-path-provisioner ─ helper Pod ─▶ 그 노드에 mkdir -m 0777 /opt/local-path-provisioner/pvc-..._iot_verify-results
   │
   ▼
PV pvc-... (hostPath, nodeAffinity = 그 노드) ◀── Bound ──▶ PVC
   │
   ▼
verify Pod  /results  ── verify-20261120T....Z.log
```

| 오브젝트 | 누가 만드나 | 뜻 |
| --- | --- | --- |
| **StorageClass** `local-path` | 설치 manifest | "어떻게 만들지" (플러그인 · 바인딩 시점 · 지울 때 정책) |
| **PVC** `verify-results` | 내가 (`kubectl apply`) | "이만큼 필요하다"는 신청서. Pod는 PVC 이름만 안다 |
| **PV** `pvc-...` | **provisioner가 자동** (동적 프로비저닝) | 실제 저장 공간 (여기서는 노드의 폴더) |

> step4(EKS)에서는 같은 PVC 이름으로 **EBS gp3** StorageClass를 쓴다. Pod 쪽(Job의 `claimName: verify-results`)은 그대로이고 StorageClass만 바뀐다.

---

## 2. local-path와 PVC 설계

### 2.1 파일

| 파일 | 내용 | 어떻게 넣나 |
| --- | --- | --- |
| `infra/step3/node/local-path-storage.yaml` | local-path-provisioner **v0.0.37** 공식 manifest (**바꾼 곳 없음**, 머리 주석만) | `kubectl apply` (3장) |
| `deploy/kubectl/pvc-verify-results.yaml` | PVC `verify-results` (local-path, RWO, 1Gi) | `kubectl apply`로 **직접** (chart 밖, 4장) |
| `deploy/raw/jobs/verify.yaml` | `/results`에 PVC 마운트, 출력을 파일에도 (`tee`) | `kubectl create` (5장) |

### 2.2 local-path 동작

| 항목 | 값 | 뜻 |
| --- | --- | --- |
| `volumeBindingMode` | **`WaitForFirstConsumer`** | PVC를 만들어도 바로 PV를 만들지 않는다. **Pod가 어느 노드에 놓일지 정해진 뒤** 그 노드에 만든다 (노드 디스크라 먼저 만들면 Pod가 못 올 수 있음) |
| 노드 경로 | `/opt/local-path-provisioner/<PV>_<ns>_<PVC>` | 노드의 루트 디스크(EBS 30GB). 크기 제한 없음 (`1Gi`는 신청 값일 뿐) |
| 폴더 권한 | **`mkdir -m 0777`** (helper Pod, root) | 주인은 root지만 누구나 쓸 수 있다 → UID 10001이 쓴다 |
| PV 종류 | **hostPath** + `nodeAffinity` | 그 노드에만 있다 → 이 PVC를 쓰는 Pod는 **그 노드에만** 놓인다 |
| `reclaimPolicy` | **`Delete`** | **PVC를 지우면 폴더도 지운다** (그래서 PVC는 chart 밖) |
| `accessModes` | `ReadWriteOnce` | 한 노드에서만 마운트 (verify는 한 번에 하나만 돈다) |

### 2.3 fsGroup이 소용없는 이유

3.6에서 verify Job에 `fsGroup: 10001`을 넣었다 (인증서 Secret을 UID 10001이 읽게). fsGroup은 kubelet이 볼륨 파일의 그룹을 바꿔 주는 기능인데, **hostPath 볼륨은 대상이 아니다** (노드의 아무 폴더나 가리킬 수 있어 바꾸면 위험). 그래서 local-path 폴더는 `root:root`로 남고, 쓸 수 있는 이유는 **폴더가 `0777`이기 때문**이다. 6장에서 확인한다.

| 볼륨 | fsGroup 적용 | verify가 읽기 · 쓰기 |
| --- | --- | --- |
| Secret `iot-device-cert` | **됨** (그룹 10001, `0440`) | 개인 키 읽기 O |
| PVC `verify-results` (local-path) | **안 됨** (root:root `0777`) | 쓰기 O (모두에게 열린 폴더라서) |
| (step4) EBS gp3 PVC | 됨 (새 디스크를 그룹 10001로) | 쓰기 O |

### 2.4 verify Job 변경

이미지(코드)는 그대로 두고 명령만 감쌌다. **설명용이다 — WSL에 붙여 넣지 않는다** (Pod 안에서 Job이 실행하는 내용이라, WSL에서 치면 `/results`가 없어 종료 코드 3으로 터미널이 닫힌다):

```txt
set -o pipefail
f=/results/verify-$(date -u +%Y%m%dT%H%M%SZ).log
touch "$f" || { echo "/results에 쓸 수 없다 (uid $(id -u))" >&2; exit 3; }
echo "결과 파일: $f (노드 $NODE_NAME, uid $(id -u))"
python -m sim.verify 2>&1 | tee -a "$f"      # 화면(Pod 로그)과 파일 둘 다
rc=$?
echo "== /results (이 PVC에 쌓인 결과)"; ls -ln /results
exit $rc                                    # verify의 종료 코드 그대로 (pipefail)
```

- 파일 이름은 **UTC 시각** → 실행마다 새 파일, 이름 순서 = 시간 순서.
- 쓸 수 없으면 verify를 돌리지 않고 **종료 코드 3**으로 끝난다 (4분 기다린 뒤에 알게 되지 않게).
- `NODE_NAME`은 Downward API(`spec.nodeName`)로 넣었다 → 로그 첫 줄에 어느 노드에서 돌았는지 보인다.

---

## 3. local-path 설치

```bash
cd ~/iot-cloud/iot-app
scp infra/step3/node/local-path-storage.yaml cp:k8s/
ssh cp 'kubectl apply -f k8s/local-path-storage.yaml'
ssh cp 'kubectl -n local-path-storage rollout status deploy/local-path-provisioner --timeout=120s; kubectl get pods -n local-path-storage -o wide; kubectl get storageclass'
```

**이렇게 보이면 성공**:

```txt
namespace/local-path-storage created
serviceaccount/local-path-provisioner-service-account created
role.rbac.authorization.k8s.io/local-path-provisioner-role created
clusterrole.rbac.authorization.k8s.io/local-path-provisioner-role created
rolebinding.rbac.authorization.k8s.io/local-path-provisioner-bind created
clusterrolebinding.rbac.authorization.k8s.io/local-path-provisioner-bind created
deployment.apps/local-path-provisioner created
storageclass.storage.k8s.io/local-path created
configmap/local-path-config created
deployment "local-path-provisioner" successfully rolled out
NAME                                      READY   STATUS    RESTARTS   AGE   IP            NODE
local-path-provisioner-xxxxxxxxxx-xxxxx   1/1     Running   0          20s   10.244.x.x    worker1
NAME         PROVISIONER             RECLAIMPOLICY   VOLUMEBINDINGMODE      ALLOWVOLUMEEXPANSION   AGE
local-path   rancher.io/local-path   Delete          WaitForFirstConsumer   false                  20s
```

- **`WaitForFirstConsumer`** · **`Delete`** = 2.2 표의 두 값.
- 이름 옆에 `(default)`가 없다 = 기본 StorageClass가 아니다. PVC에 `storageClassName: local-path`를 **직접 적었다** (적지 않은 PVC는 아무것도 만들지 않고 `Pending`).
- provisioner는 Deployment 하나뿐이다. 노드마다 도는 것이 아니라, 폴더가 필요할 때 그 노드에 **helper Pod**를 잠깐 띄운다 (5장에서 보인다).

---

## 4. PVC 만들기: 바인딩 지연 관찰

```bash
scp deploy/kubectl/pvc-verify-results.yaml cp:k8s/
ssh cp 'kubectl apply -f k8s/pvc-verify-results.yaml'
sleep 10
ssh cp 'kubectl get pvc -n iot; kubectl get pv; kubectl describe pvc -n iot verify-results | sed -n "/^Events/,\$p"'
```

**이렇게 보이면 성공**:

```txt
persistentvolumeclaim/verify-results created
NAME             STATUS    VOLUME   CAPACITY   ACCESS MODES   STORAGECLASS   AGE
verify-results   Pending                                      local-path     10s
No resources found
Events:
  Type    Reason                Age              From                         Message
  ----    ------                ----             ----                         -------
  Normal  WaitForFirstConsumer  2s (x3 over 10s) persistentvolume-controller  waiting for first consumer to be created before binding
```

- **`Pending`인데 정상**이다. 이유가 Events에 **`waiting for first consumer to be created before binding`** 으로 나온다.
- PV도 아직 **없다** (`No resources found`). 아직 어느 노드에 만들지 모르기 때문이다.

---

## 5. verify Job 1회째: 바인딩 · 결과 파일

바뀐 `verify.yaml`을 cp로 다시 복사한다 (3.6 4장과 같은 방법):

```bash
ssh cp 'rm -rf ~/k8s/raw' && scp -r deploy/raw cp:k8s/
ssh cp 'grep -n "claimName\|/results" k8s/raw/jobs/verify.yaml | head -3'
```

**이렇게 보이면 성공**: `claimName: verify-results` · `mountPath: /results` 줄이 보인다.

simulator가 꺼져 있는지 한 번 더 확인하고 Job을 만든다 (3.6 8장과 같은 이유):

```bash
pkill -f 'python -m sim'; sleep 2; pgrep -f 'python -m sim' || echo "simulator 꺼짐"
ssh cp 'kubectl create -f k8s/raw/jobs/verify.yaml'
sleep 15
ssh cp 'kubectl get pvc -n iot; kubectl get pv; kubectl get pods -n local-path-storage; kubectl get pods -n iot -l app.kubernetes.io/name=verify -o wide'
```

**이렇게 보이면 성공**:

```txt
simulator 꺼짐
job.batch/verify-xxxxx created
NAME             STATUS   VOLUME                                     CAPACITY   ACCESS MODES   STORAGECLASS   AGE
verify-results   Bound    pvc-1a2b3c4d-....-....-....-............   1Gi        RWO            local-path     3m
NAME                                       CAPACITY   ACCESS MODES   RECLAIM POLICY   STATUS   CLAIM                STORAGECLASS   AGE
pvc-1a2b3c4d-....-....-....-............   1Gi        RWO            Delete           Bound    iot/verify-results   local-path     8s
NAME                                      READY   STATUS    RESTARTS   AGE
local-path-provisioner-xxxxxxxxxx-xxxxx   1/1     Running   0          5m
NAME                 READY   STATUS    RESTARTS   AGE   IP           NODE
verify-xxxxx-yyyyy   1/1     Running   0          15s   10.244.x.x   worker2
```

- **PVC `Pending` → `Bound`**, PV `pvc-...`가 **방금(8s)** 생겼다. Pod가 노드(`worker2`)로 정해지자 그 노드에 폴더를 만들고 묶었다.
- helper Pod(`helper-pod-create-pvc-...`)는 몇 초만 떠서 폴더를 만들고 지워진다. 운 좋으면 `Completed`로 보인다.
- **verify Pod의 NODE를 적어 둔다** (7 · 8장에서 같은 노드인지 본다).

과정은 이벤트로도 남는다:

```bash
ssh cp 'kubectl describe pvc -n iot verify-results | sed -n "/^Events/,\$p"'
```

**이렇게 보이면 성공**: `WaitForFirstConsumer` 다음에 **`Provisioning`** (`External provisioner is provisioning volume for claim "iot/verify-results"`) → **`ProvisioningSucceeded`**.

로그를 따라간다 (약 4분):

```bash
ssh cp 'kubectl logs -n iot -f -l app.kubernetes.io/name=verify --tail=-1'
```

**이렇게 보이면 성공** (처음 · 끝 부분):

```txt
결과 파일: /results/verify-20261120T....Z.log (노드 worker2, uid 10001)
시나리오 검증 시작 (API http://dashboard-api:8000). 약 4분 걸립니다 ...
...
결과: 16개 중 16개 통과
== /results (이 PVC에 쌓인 결과)
total 8
-rw-r--r-- 1 10001 10001 2xxx Nov 20 ..:.. verify-20261120T....Z.log
```

- 첫 줄 **`uid 10001`** · 끝 **`ls`에 파일 1개** = 루트가 아닌 사용자로 PVC에 썼다 (`touch` 실패면 여기까지 오지 않고 종료 코드 3).
- 파일 주인 **`10001 10001`** = 컨테이너 사용자 그대로. 크기는 화면 출력 전체(수 KB).

> 2회째는 7장에서 한다. simulator는 꺼 둔 채로 6장으로 넘어간다 (6장은 1분이면 끝).

---

## 6. PV · 노드 폴더 확인 (nodeAffinity · 권한)

```bash
ssh cp 'kubectl get pv -o custom-columns=NAME:.metadata.name,CLAIM:.spec.claimRef.name,NODE:.spec.nodeAffinity.required.nodeSelectorTerms[0].matchExpressions[0].values[0],PATH:.spec.hostPath.path,RECLAIM:.spec.persistentVolumeReclaimPolicy'
```

**이렇게 보이면 성공**:

```txt
NAME                                       CLAIM            NODE      PATH                                                                              RECLAIM
pvc-1a2b3c4d-....-....-....-............   verify-results   worker2   /opt/local-path-provisioner/pvc-1a2b3c4d-...._iot_verify-results                 Delete
```

| 칸 | 뜻 |
| --- | --- |
| **NODE `worker2`** | PV의 `nodeAffinity`. 이 PV를 쓰는 Pod는 **이 노드에만** 놓인다 |
| **PATH** | 노드의 실제 폴더 (`hostPath`). 이름 = `<PV>_<ns>_<PVC>` |
| RECLAIM `Delete` | PVC를 지우면 provisioner가 이 폴더도 지운다 |

노드에 들어가 폴더를 본다 (위 NODE · PATH를 변수로 받아 그대로 쓴다):

```bash
NODE=$(ssh cp "kubectl get pv -o jsonpath='{.items[?(@.spec.claimRef.name==\"verify-results\")].spec.nodeAffinity.required.nodeSelectorTerms[0].matchExpressions[0].values[0]}'")
DIR=$(ssh cp "kubectl get pv -o jsonpath='{.items[?(@.spec.claimRef.name==\"verify-results\")].spec.hostPath.path}'")
echo "$NODE $DIR"
ssh "$NODE" "stat -c '%U:%G %a %n' /opt/local-path-provisioner \"$DIR\"; ls -ln \"$DIR\""
```

**이렇게 보이면 성공**:

```txt
worker2 /opt/local-path-provisioner/pvc-1a2b3c4d-...._iot_verify-results
root:root 755 /opt/local-path-provisioner
root:root 777 /opt/local-path-provisioner/pvc-1a2b3c4d-...._iot_verify-results
total 8
-rw-r--r--. 1 10001 10001 2xxx Nov 20 ..:.. verify-20261120T....Z.log
```

- 폴더는 **`root:root 777`** = fsGroup(10001)이 적용되지 않았고(2.3), 누구나 쓸 수 있어서 UID 10001이 썼다.
- 파일 주인은 숫자 **`10001`** (노드에는 그런 사용자가 없어 이름 대신 숫자). 끝의 `.`은 SELinux 표시다.
- 다른 worker에는 이 폴더가 **없다**: `ssh <다른 worker> ls /opt/local-path-provisioner` → `No such file or directory` 또는 빈 목록.

> **보안 메모**: `0777` 폴더는 그 노드에서 누구나 쓸 수 있다. 노드에 접근할 수 있는 사람이 결과 파일을 바꿀 수 있다는 뜻이다. 실습 결과 보관에는 충분하고, step4의 EBS는 fsGroup으로 그룹만 쓰게 된다.

---

## 7. verify Job 2회째: 같은 노드 · 파일 2개

1회째가 끝났는지 확인하고(`Completed`) 바로 2회째를 만든다. simulator는 계속 꺼져 있어야 한다.

```bash
ssh cp 'kubectl get pods -n iot -l app.kubernetes.io/name=verify -o wide'
pgrep -f 'python -m sim' || echo "simulator 꺼짐"
ssh cp 'kubectl create -f k8s/raw/jobs/verify.yaml'
sleep 10
ssh cp 'kubectl get pods -n iot -l app.kubernetes.io/name=verify -o wide --sort-by=.metadata.creationTimestamp'
```

**이렇게 보이면 성공**:

```txt
NAME                 READY   STATUS      RESTARTS   AGE   IP           NODE
verify-xxxxx-yyyyy   0/1     Completed   0          6m    10.244.x.x   worker2
simulator 꺼짐
job.batch/verify-zzzzz created
NAME                 READY   STATUS      RESTARTS   AGE   IP           NODE
verify-xxxxx-yyyyy   0/1     Completed   0          6m    10.244.x.x   worker2
verify-zzzzz-wwwww   1/1     Running     0          10s   10.244.x.x   worker2
```

- 2회째도 **같은 노드(`worker2`)**. 우연이 아니라 PV의 nodeAffinity 때문이다 (8장에서 다른 노드로 못 가는 것을 본다).
- 직전 알림이 5분 안이면 verify가 중복 방지 창을 기다려서 **최대 5분 더** 걸린다 (verify가 스스로 안내).

끝까지 따라간다:

```bash
ssh cp 'kubectl logs -n iot -f job/$(kubectl get jobs -n iot -l app.kubernetes.io/name=verify --sort-by=.metadata.creationTimestamp -o jsonpath="{.items[-1].metadata.name}") | tail -5'
```

**이렇게 보이면 성공**:

```txt
결과: 16개 중 16개 통과
== /results (이 PVC에 쌓인 결과)
total 16
-rw-r--r-- 1 10001 10001 2xxx Nov 20 ..:.. verify-20261120T....Z.log
-rw-r--r-- 1 10001 10001 2xxx Nov 20 ..:.. verify-20261120T....Z.log
```

**결과 파일 2개** = 이번 단계의 완료 기준. 1회째 Pod는 이미 끝나서 지워져도(또는 Job이 하루 뒤 지워져도) 파일은 PVC에 남아 있다.

끝나도 **simulator는 켜지 않는다** (3.6부터 확인할 때만 켠다).

---

## 8. 확인 실습: 그 노드를 cordon → Pending

**PV가 있는 노드에 Pod를 놓을 수 없으면 어떻게 되는지** 본다. 그 노드를 cordon(새 Pod 배치 금지)하고 Job을 만든다. Pod는 **실행되지 않고** `Pending`에 머무른다. **반드시 Job을 지운 뒤** uncordon 한다 (먼저 풀면 verify가 그대로 돌아 결과 파일 · 알림 메일이 하나 더 생긴다).

```bash
NODE=$(ssh cp "kubectl get pv -o jsonpath='{.items[?(@.spec.claimRef.name==\"verify-results\")].spec.nodeAffinity.required.nodeSelectorTerms[0].matchExpressions[0].values[0]}'")
echo "PV 노드: $NODE"
ssh cp "kubectl cordon $NODE"
JOB=$(ssh cp 'kubectl create -f k8s/raw/jobs/verify.yaml -o name'); echo "$JOB"
sleep 10
ssh cp "kubectl get pods -n iot -l batch.kubernetes.io/job-name=${JOB#job.batch/}; kubectl get events -n iot --field-selector reason=FailedScheduling --sort-by=.lastTimestamp | tail -1"
```

**이렇게 보이면 성공**:

```txt
PV 노드: worker2
node/worker2 cordoned
job.batch/verify-vvvvv
NAME                 READY   STATUS    RESTARTS   AGE
verify-vvvvv-uuuuu   0/1     Pending   0          10s
... FailedScheduling ... 0/3 nodes are available: 1 node(s) didn't match PersistentVolume's node affinity, 1 node(s) had untolerated taint(s), 1 node(s) were unschedulable. ... Preemption is not helpful for scheduling.
```

| 노드 | 왜 못 가나 |
| --- | --- |
| cp | `control-plane` taint (3.3) |
| 다른 worker | **`didn't match PersistentVolume's node affinity`** = PV가 그 노드에 없다 (버전에 따라 `volume node affinity conflict`로도 나온다) |
| PV 노드 | **`unschedulable`** = 방금 cordon |

local-path는 **노드에 묶인 저장소**라서, 그 노드가 없거나 못 쓰면 이 PVC를 쓰는 Pod는 **어디에도 갈 수 없다** (데이터가 다른 노드로 따라가지 않는다). EBS(step4)는 같은 가용 영역 안이면 다른 노드로 붙여 옮길 수 있다.

되돌린다 (**Job 먼저 지우고** uncordon):

```bash
ssh cp "kubectl delete -n iot $JOB && kubectl uncordon $NODE"
ssh cp 'kubectl get nodes; kubectl get pods -n iot -l app.kubernetes.io/name=verify'
```

**이렇게 보이면 성공**: `job.batch "verify-vvvvv" deleted` · `node/worker2 uncordoned`, 노드 3대 **`Ready`** (`SchedulingDisabled` 없음), verify Pod는 1 · 2회째 `Completed` 두 개만.

> cordon은 **이미 떠 있는 Pod를 옮기지 않는다** (앱 3개는 그대로). Pod를 내보내는 drain은 3.10에서 PDB와 함께 한다.

---

## 9. 결과 파일 꺼내 보기

Pod가 없어도 노드에서 바로 읽을 수 있다 (파일이 `644`라 sudo 필요 없음):

```bash
ssh "$NODE" "tail -n 1 $DIR/verify-*.log"
mkdir -p ~/iot-verify-results && scp "$NODE:$DIR/verify-*.log" ~/iot-verify-results/ && ls -l ~/iot-verify-results
```

`NODE` · `DIR`가 비어 있으면(새 터미널) 6장의 두 줄을 다시 실행한다.

**이렇게 보이면 성공**:

```txt
==> /opt/local-path-provisioner/pvc-...._iot_verify-results/verify-20261120T....Z.log <==
결과: 16개 중 16개 통과

==> /opt/local-path-provisioner/pvc-...._iot_verify-results/verify-20261120T....Z.log <==
결과: 16개 중 16개 통과
-rw-r--r-- 1 <나> <나> 2xxx ... verify-20261120T....Z.log
-rw-r--r-- 1 <나> <나> 2xxx ... verify-20261120T....Z.log
```

- 결과 파일은 레포 밖 `~/iot-verify-results/`로 받는다 (3.14 보고서 재료).

> 클러스터 안에서 보려면 PVC를 마운트한 Pod가 필요하다. 그 Pod도 **같은 노드**에만 뜬다 (8장). 이번에는 노드 SSH로 충분하다.

---

## 10. 끄고 켤 때 · 다음 단계로 넘기는 것

**단계를 마칠 때 (요금 멈추기)**: 3.6 10장과 같다. 이 한 줄을 실행한다.

```bash
cd ~/iot-cloud/iot-app
bash infra/step3/stop-step.sh
```

**이렇게 보이면 성공** (끝 부분):

```txt
== 4/4 남은 요금 점검 (리전 ap-northeast-2)
iot-step3-instance-cp	stopped	-
iot-step3-instance-worker1	stopped	-
iot-step3-instance-worker2	stopped	-
EBS 볼륨          3개 · 90GB   (정지해도 과금. 지우는 것은 3.14)
Elastic IP        0개           (0이어야 함)
NAT Gateway       0개           (0이어야 함)
Load Balancer     0개           (0이어야 함, step3는 NodePort)
SQS 메시지        본 큐 0 · DLQ 0   (본 큐가 늘면 누군가 아직 보내는 중)
...
끝: 시간당 요금 없음. 남는 것은 EBS 90GB 저장 요금뿐이다.
다음 단계 시작: bash infra/step3/ec2/start-cluster.sh
```

| 스크립트가 하는 일 | 이유 |
| --- | --- |
| 1 WSL simulator · port-forward 끄기 | simulator가 돌면 IoT Core 연결 · 메시지 · SQS · DynamoDB 요청이 계속 과금된다 |
| 2 verify Job이 돌고 있으면 멈춤 | 중간에 끄면 결과가 남지 않는다 (끝난 뒤 다시 실행) |
| 3 EC2 정지 (`stop-cluster.sh`, worker → cp) | **가장 큰 요금** (t3.medium 3대 · 공인 IPv4 3개는 켜져 있는 시간만큼) |
| 4 남은 요금 점검 | 인스턴스 모두 `stopped`, Elastic IP · NAT · LB 0개, 큐에 쌓이는 메시지 없음 |

- **지우지는 않는다.** SQS · SNS · DynamoDB(온디맨드) · IoT Core · Logs는 **쓴 만큼만** 과금되므로 보내는 쪽만 끄면 0에 가깝고, 다음 단계에서 그대로 이어 쓴다. 정지한 동안 남는 요금은 **EBS 90GB 저장**뿐이다. 모두 지우는 것은 3.14.
- 다음 단계를 시작할 때는 `bash infra/step3/ec2/start-cluster.sh` (노드 Ready 확인 후 진행). simulator는 켜지 않는다.

- **끄고 켜도 결과는 남는다.** 폴더는 노드의 EBS 루트 디스크에 있고, EC2 정지 · 시작은 디스크를 지우지 않는다. 다음에 켜면 PV 노드(6장)에 그대로 있다.
- **지워지는 경우**: PVC 삭제(`reclaimPolicy: Delete`), 그 노드 EC2 삭제(3.14). PVC는 chart 밖이라 3.12 · 3.13에서 앱을 지우고 다시 깔아도 남는다.
- 지금 Job은 실행마다 파일을 하나씩 더한다. 오래된 파일을 지우는 것은 넣지 않았다 (한 개에 수 KB).

| 다음에서 | 이번 것 |
| --- | --- |
| 3.8 Gateway | 변화 없음 |
| 3.10 drain | **PV 노드를 drain하면 verify만 그 노드에 묶여 있다** (앱은 다른 노드로 옮겨 감). 결과 보관용이라 그대로 둔다 |
| 3.12 chart | verify Job은 `claimName: verify-results` 이름만 참조, PVC 파일 `deploy/kubectl/pvc-verify-results.yaml`은 chart 밖 |
| 3.13 eks overlay | local-path 대신 EBS gp3 StorageClass (PVC 파일은 step4에서 따로) |

---

## 11. 문제 해결

| 증상 | 원인 | 해결 |
| --- | --- | --- |
| 4장 PVC `Pending`, Events가 `WaitForFirstConsumer`가 아님 · 없음 | StorageClass 이름 틀림 · 설치 안 됨 | `kubectl get sc`에 `local-path`, PVC의 `storageClassName` |
| Job Pod `Pending`, `persistentvolumeclaim "verify-results" not found` | 4장 PVC를 안 만듦 | 4장 먼저. Job은 지우고 다시 `create` |
| PVC가 계속 `Pending`, Pod도 `Pending` | provisioner가 폴더를 못 만듦 | `kubectl logs -n local-path-storage deploy/local-path-provisioner`, `kubectl get pods -n local-path-storage` (helper Pod `ErrImagePull`이면 `busybox` 받기 실패) |
| helper Pod `ErrImagePull` · `toomanyrequests` | Docker Hub 내려받기 제한 | 잠시 뒤 다시. 계속되면 `docker login` 계정으로 imagePullSecret (step3 범위 밖) |
| verify 종료 코드 **3**, `/results에 쓸 수 없다` | 폴더 권한이 `0777`이 아님 | 6장 `stat`. ConfigMap `local-path-config`의 `setup`이 `mkdir -m 0777`인지 (원본 그대로여야 함) |
| `Permission denied`인데 폴더는 `777` | SELinux enforcing | `ssh $NODE getenforce` → `Permissive`여야 함 (3.1). 바뀌었으면 3.1 다시 |
| 2회째 Pod가 1회째와 다른 노드 | PVC를 지웠다 다시 만듦 (새 PV) | `kubectl get pv` AGE 확인. 이전 결과는 지워졌다 |
| 8장 Pending 메시지에 `didn't match PersistentVolume's node affinity`가 없음 | 다른 worker도 cordon · NotReady | `kubectl get nodes` |
| 8장 뒤 verify가 돌기 시작함 | Job을 지우기 전에 uncordon | `kubectl delete job -n iot <이름>` (이미 생긴 결과 파일은 3회째로 남는다) |
| `ssh worker2`가 안 됨 | `ssh_config`에 이름 없음 · 노드 IP 바뀜 | `start-cluster.sh`가 다시 쓴 `ssh_config` 확인 (3.0) |

---

## 12. 결과 요약

### 완료 기준

| 확인 | 기준 | 어디서 |
| --- | --- | --- |
| 설치 | `local-path-provisioner` `Running`, StorageClass `local-path` **`WaitForFirstConsumer`** · `Delete` | 3장 |
| 바인딩 지연 | PVC 만든 직후 **`Pending` + `WaitForFirstConsumer` 이벤트, PV 없음** | 4장 |
| 바인딩 | 첫 verify Pod가 놓이자 PV 생성 · **`Bound`** | 5장 |
| 권한 | 폴더 `root:root 777`, 파일 주인 **10001** (fsGroup 미적용) | 5 · 6장 |
| 노드 고정 | PV nodeAffinity = verify가 돈 노드, 2회째도 같은 노드 | 6 · 7장 |
| **결과 보관** | **두 번 실행한 결과 파일 2개가 PVC에 남음, 둘 다 16/16** | 7 · 9장 |
| 확인 실습 | cordon → `didn't match PersistentVolume's node affinity` · `Pending` → Job 삭제 · uncordon | 8장 |
| 정리 | `stop-step.sh` 끝에 **`시간당 요금 없음`** (EC2 3대 `stopped`) | 10장 |

### 상태 (시작 → 끝)

| 항목 | 시작 (3.6 끝) | 끝 (3.7) |
| --- | --- | --- |
| 스토리지 | 없음 | local-path v0.0.37 (ns `local-path-storage`), StorageClass `local-path` |
| PVC / PV | 없음 | `iot/verify-results` ↔ `pvc-...` (한 worker의 `/opt/local-path-provisioner/...`) |
| verify 결과 | Pod 로그 (하루) | + PVC 파일 (`verify-<UTC>.log`, 실행마다 하나) |
| chart 밖 오브젝트 | Secret 3 · ConfigMap `iot-aws` | + **PVC `verify-results`** |

### 실제 실행 결과 (실행 후 채움)

| 항목 | 결과 |
| --- | --- |
| 실행 날짜 | |
| PV가 놓인 노드 | |
| 1회째 · 2회째 결과 · 걸린 시간 | |
| 8장 FailedScheduling 메시지 | |

다음 단계: **3.8 Gateway API로 외부 노출** (Envoy Gateway, NodePort 30080, HTTPRoute `/api` · `/`).
