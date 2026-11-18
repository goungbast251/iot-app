# step3.2 따라 하기: Control Plane 구성 (kubeadm init)

step3.1에서 준비한 cp 노드에 **`kubeadm init`** 으로 Control Plane(etcd · kube-apiserver · kube-controller-manager · kube-scheduler)을 띄운다. 이 단계가 끝나면 `kubectl`로 클러스터에 접속할 수 있다. 노드는 아직 **NotReady**다 (네트워크 플러그인은 3.4).

| 이번에 하는 것 | 결과 |
| --- | --- |
| 설정 파일 `kubeadm-config.yaml` 준비 | advertise 주소 · 버전 · Pod/Service 대역 · kubelet 서빙 인증서 |
| (배우기) 인증서 · kubeconfig만 먼저 만들어 보기 | 클러스터의 신뢰 구조 확인 후 지움 |
| `kubeadm init` | cp에 Control Plane static Pod 4개, CoreDNS · kube-proxy |
| join 명령 보관 | 3.3에서 worker 조인에 씀 (레포 밖 `~/.iot-step3/`) |
| `kubectl` 접속 · 상태 기록 | cp `NotReady`, CoreDNS `Pending` (3.4 전과 후 비교용) |
| cp 서빙 인증서 CSR 승인 | kubelet(10250)이 클러스터 CA 인증서를 받음 |

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다.
- 상자 위에 **어디서 실행하는지**(`WSL` 또는 `[rocky@cp ~]$`)를 적었다. 이번 단계는 **worker 노드를 쓰지 않는다**.
- 상자마다 **"이렇게 보이면 성공"** 출력이 있다. 다르면 11. 문제 해결에서 같은 증상을 찾는다.

> **이 문서의 출력은 아직 실제 결과가 아니다.** 참고 강의 "Kubernetes Core" 02-02 ~ 02-04의 출력 예(로컬 VM · arm64)를 EC2에 맞게 옮긴 것이다. 실제로 실행한 뒤 화면 그림과 함께 바꿔 넣는다.<br />
> 시간 · 컨테이너 ID · Pod 이름 끝부분 · 토큰은 내 화면과 다르다. **굵은 글자**가 같으면 성공이다.

---

## 목차

- 0. 시작 전에
- 1. 왜 하나 (kubeadm이 하는 일)
- 2. 설정 파일 준비
- 3. (배우기) 인증서 · kubeconfig만 먼저 만들어 보기
- 4. kubeadm init
- 5. join 명령 보관
- 6. 노드에서 Control Plane 확인 (kubectl 없이)
- 7. kubectl 접속
- 8. 구축 직후 상태 기록
- 9. cp 서빙 인증서 CSR 승인
- 10. 다시 켜도 그대로인지 · 스냅샷 (선택)
- 11. 문제 해결
- 12. 결과 요약

---

## 0. 시작 전에

| 항목 | 확인 (WSL) | 이렇게 나오면 됨 |
| --- | --- | --- |
| step3.1 완료 | `ssh cp 'sudo crictl version \| tail -1; kubeadm version -o short; systemctl is-active kubelet'` | `RuntimeApiVersion:  v1` · `v1.36.5` · `activating` |
| 최신 코드 | `cd ~/iot-cloud/iot-app && git pull && ls infra/step3/node/` | `kubeadm-config.yaml  prepare-node.sh` |

노드가 꺼져 있으면 먼저 `bash infra/step3/ec2/start-cluster.sh`.

---

## 1. 왜 하나 (kubeadm이 하는 일)

kubeadm은 클러스터를 **처음 띄우는(부트스트랩)** 도구다. 할 일과 안 할 일이 정해져 있다.

| 누가 | 무엇 | 언제 |
| --- | --- | --- |
| 사용자 | 노드 준비 (OS · containerd · kubelet) | 3.1 (끝남) |
| **kubeadm** | **인증서 · kubeconfig · Control Plane static Pod · 조인 수단 · CoreDNS · kube-proxy** | **3.2 (`init`) · 3.3 (`join`)** |
| 사용자 | 네트워크 플러그인 · 외부 노출 · 스토리지 · metrics-server | 3.4 Calico · 3.7 local-path · 3.8 Envoy Gateway · 3.10 |

`kubeadm init`은 명령 하나지만 안에서 14개 단계(phase)를 순서대로 한다. 만드는 것으로 묶으면 5개다:

| 묶음 | 단계 (출력 줄 앞의 `[ ]`) | 만드는 것 |
| --- | --- | --- |
| ① 사전 검사 | `[preflight]` | 없음. swap · 런타임 · 포트를 검사하고 이미지를 받는다 (3.1이 이걸 통과하려는 준비) |
| ② 신뢰 구조 | `[certs]` · `[kubeconfig]` | `/etc/kubernetes/pki/` 인증서 · 키, `/etc/kubernetes/*.conf` |
| ③ Control Plane 기동 | `[etcd]` · `[control-plane]` · `[kubelet-start]` · `[wait-control-plane]` | `/etc/kubernetes/manifests/` static Pod 4개, kubelet 설정 → 기동 |
| ④ 클러스터 등록 | `[upload-config]` · `[mark-control-plane]` · `[bootstrap-token]` · `[kubelet-finalize]` | 설정 ConfigMap, cp의 label · taint, 조인 토큰 |
| ⑤ 애드온 · 조인 안내 | `[addons]` · 안내문 | CoreDNS · kube-proxy, `kubeadm join ...` 명령 |

**3장**에서 ②만 따로 해 보고(지움), **4장**에서 전체를 실행한다.

---

## 2. 설정 파일 준비

### 2.1 내용

`infra/step3/node/kubeadm-config.yaml` (강의 02-03과 같은 내용):

```yaml
apiVersion: kubeadm.k8s.io/v1beta4
kind: InitConfiguration
localAPIEndpoint:
  advertiseAddress: 192.168.56.10
---
apiVersion: kubeadm.k8s.io/v1beta4
kind: ClusterConfiguration
kubernetesVersion: v1.36.5
networking:
  podSubnet: 10.244.0.0/16
  serviceSubnet: 10.96.0.0/12
---
apiVersion: kubelet.config.k8s.io/v1beta1
kind: KubeletConfiguration
serverTLSBootstrap: true
```

| 필드 | 값 | 왜 |
| --- | --- | --- |
| `advertiseAddress` | `192.168.56.10` | apiserver가 "나는 여기 있다"고 알리는 주소. 인증서 SAN에도 들어간다. worker가 이 주소로 붙는다 |
| `kubernetesVersion` | `v1.36.5` | 3.1에서 설치한 패키지와 같게 고정. 안 적으면 그날의 최신 1.36.x로 올라갈 수 있다 |
| `podSubnet` | `10.244.0.0/16` | Pod IP 대역. 3.4 Calico와 같은 값 |
| `serviceSubnet` | `10.96.0.0/12` | Service IP 대역 (기본값과 같지만 명시) |
| `serverTLSBootstrap` | `true` | kubelet의 서빙 인증서(10250)를 클러스터 CA에서 받는다 → 9장에서 승인 |

> 두 대역은 노드가 붙은 네트워크와 **겹치면 안 된다**. EC2 VPC는 `192.168.0.0/16`이라 `10.244.0.0/16` · `10.96.0.0/12`와 겹치지 않는다.<br />
> EC2는 eth0 하나라 advertise 주소를 안 적어도 같은 값이 잡히지만, 강의처럼 명시한다 (어느 주소로 알릴지 문서에 남는다).

### 2.2 cp로 복사하고 검사

**WSL**:

```bash
cd ~/iot-cloud/iot-app
ssh cp 'mkdir -p ~/k8s'
scp infra/step3/node/kubeadm-config.yaml cp:k8s/
ssh cp
```

**[rocky@cp ~]$**

```bash
cd ~/k8s
sudo kubeadm config validate --config kubeadm-config.yaml && echo VALID
```

**이렇게 보이면 성공**: 마지막 줄 **`VALID`** (앞에 경고 줄이 없거나, 있어도 `error`가 없으면 됨).

이제부터 9장까지는 **cp 안의 `~/k8s`** 에서 실행한다.

---

## 3. (배우기) 인증서 · kubeconfig만 먼저 만들어 보기

`kubeadm init` 전에 ② 신뢰 구조 단계만 따로 실행해, 클러스터 부품들이 **서로를 어떻게 믿는지** 파일로 확인한다. 확인이 끝나면 **지운다** (4장의 `init`이 처음부터 다시 만들게).

> 바쁘면 이 장은 건너뛰고 4장으로 가도 된다. 결과물은 같다.

### 3.1 인증서 만들기

**[rocky@cp ~/k8s]$**

```bash
sudo kubeadm init phase certs all --config kubeadm-config.yaml
```

**이렇게 보이면 성공** (중간 생략):

```txt
[certs] Using certificateDir folder "/etc/kubernetes/pki"
[certs] Generating "ca" certificate and key
[certs] Generating "apiserver" certificate and key
[certs] apiserver serving cert is signed for DNS names [cp kubernetes kubernetes.default kubernetes.default.svc kubernetes.default.svc.cluster.local] and IPs [10.96.0.1 192.168.56.10]
...
[certs] Generating "etcd/ca" certificate and key
...
[certs] Generating "sa" key and public key
```

CA는 **3개**로 나뉜다:

| CA | 서명하는 것 | 파일 |
| --- | --- | --- |
| 클러스터 CA (`kubernetes`) | apiserver 서버 인증서, 관리자 · 부품의 클라이언트 인증서 | `pki/ca.crt` |
| etcd CA (`etcd-ca`) | etcd 서버 · 피어 인증서, **apiserver의 etcd 접속용** 인증서 | `pki/etcd/ca.crt` |
| front-proxy CA | API 확장(metrics-server 등)으로 넘기는 요청용 | `pki/front-proxy-ca.crt` |

etcd는 etcd CA가 서명한 인증서만 받는다 → **etcd에 붙을 수 있는 건 apiserver 하나뿐**이다. 클러스터의 모든 데이터가 etcd에 있으므로 출입구를 하나로 좁힌 것이다.

### 3.2 apiserver 인증서의 SAN

```bash
sudo openssl x509 -in /etc/kubernetes/pki/apiserver.crt -noout -subject -issuer -dates -ext subjectAltName
```

**이렇게 보이면 성공**:

```txt
subject=CN=kube-apiserver
issuer=CN=kubernetes
notBefore=Nov .. ..:..:.. 2026 GMT
notAfter=Nov .. ..:..:.. 2027 GMT
X509v3 Subject Alternative Name:
    DNS:cp, DNS:kubernetes, DNS:kubernetes.default, DNS:kubernetes.default.svc, DNS:kubernetes.default.svc.cluster.local, IP Address:10.96.0.1, IP Address:192.168.56.10
```

| SAN | 누가 이 이름으로 접속하나 |
| --- | --- |
| `cp` | 노드 이름으로 |
| `kubernetes.default.svc...` | Pod가 클러스터 DNS 이름으로 |
| `10.96.0.1` | Pod가 apiserver의 Service 주소로 (Service 대역의 첫 주소) |
| **`192.168.56.10`** | **worker와 관리자가 advertise 주소로** |

접속한 주소가 SAN에 없으면 인증서 검증에 실패한다. 직접 확인한다:

```bash
sudo openssl verify -CAfile /etc/kubernetes/pki/ca.crt -verify_ip 192.168.56.10 /etc/kubernetes/pki/apiserver.crt
PUB=$(curl -s https://checkip.amazonaws.com); echo "cp 공인 IP: $PUB"
sudo openssl verify -CAfile /etc/kubernetes/pki/ca.crt -verify_ip "$PUB" /etc/kubernetes/pki/apiserver.crt
```

**이렇게 보이면 성공**:

```txt
/etc/kubernetes/pki/apiserver.crt: OK
cp 공인 IP: 13.xxx.xxx.xxx
CN=kube-apiserver
error 64 at 0 depth lookup: IP address mismatch
error /etc/kubernetes/pki/apiserver.crt: verification failed
```

사설 IP는 **`OK`**, cp의 **공인 IP는 `IP address mismatch`**. 공인 IP는 SAN에 없으므로, 노트북에서 공인 IP로 apiserver에 붙으면 인증서 검증에서 막힌다. 그래서 step3는 **cp에 SSH로 들어가서 `kubectl`을 쓴다** (보안 그룹도 6443을 밖에 열지 않았다).

### 3.3 etcd 인증서는 다른 CA

```bash
sudo openssl x509 -in /etc/kubernetes/pki/apiserver-etcd-client.crt -noout -subject -issuer
sudo openssl verify -CAfile /etc/kubernetes/pki/etcd/ca.crt /etc/kubernetes/pki/apiserver-etcd-client.crt
sudo openssl verify -CAfile /etc/kubernetes/pki/etcd/ca.crt /etc/kubernetes/pki/apiserver.crt
```

**이렇게 보이면 성공**:

```txt
subject=CN=kube-apiserver-etcd-client
issuer=CN=etcd-ca
/etc/kubernetes/pki/apiserver-etcd-client.crt: OK
CN=kube-apiserver
error 20 at 0 depth lookup: unable to get local issuer certificate
error /etc/kubernetes/pki/apiserver.crt: verification failed
```

etcd CA로 검증하면 **etcd CA가 발급한 것만 통과**한다. etcd가 접속을 허용하는 기준이 이것이다.

### 3.4 kubeconfig 만들기 · 관리자가 둘인 이유

```bash
sudo kubeadm init phase kubeconfig all --config kubeadm-config.yaml
for f in admin super-admin kubelet; do
  printf '%-12s ' $f
  sudo kubectl config view --raw --kubeconfig /etc/kubernetes/$f.conf -o jsonpath='{.users[0].user.client-certificate-data}' | base64 -d | openssl x509 -noout -subject
done
```

**이렇게 보이면 성공**:

```txt
[kubeconfig] Writing "admin.conf" kubeconfig file
[kubeconfig] Writing "super-admin.conf" kubeconfig file
[kubeconfig] Writing "kubelet.conf" kubeconfig file
[kubeconfig] Writing "controller-manager.conf" kubeconfig file
[kubeconfig] Writing "scheduler.conf" kubeconfig file
admin        subject=O=kubeadm:cluster-admins, CN=kubernetes-admin
super-admin  subject=O=system:masters, CN=kubernetes-super-admin
kubelet      subject=O=system:nodes, CN=system:node:cp
```

apiserver는 인증서의 **CN을 사용자 이름, O를 그룹**으로 읽는다.

| 파일 | 그룹 | 권한 |
| --- | --- | --- |
| **`admin.conf`** | `kubeadm:cluster-admins` | RBAC으로 `cluster-admin`에 연결 → **권한 판단을 거친다**. 평소에 쓴다 (7장) |
| `super-admin.conf` | `system:masters` | 권한 판단 없이 전부 허용. 유출되면 막을 방법이 인증서 만료 · CA 교체뿐 → **복사하지 않고 cp에만 둔다** |
| `kubelet.conf` | `system:nodes` | `system:node:cp`는 자기 노드의 것만 다루도록 제한된다 |

인증서는 **누구인지**만 증명하고, **무엇을 할 수 있는지**는 apiserver의 인가(RBAC)가 정한다. step3.11(전용 ServiceAccount)과 같은 생각이다.

### 3.5 유효기간

```bash
sudo kubeadm certs check-expiration --config kubeadm-config.yaml | head -4
```

```txt
CERTIFICATE                EXPIRES                  RESIDUAL TIME   CERTIFICATE AUTHORITY   EXTERNALLY MANAGED
admin.conf                 Nov .., 2027 ..:.. UTC   364d            ca                      no
apiserver                  Nov .., 2027 ..:.. UTC   364d            ca                      no
apiserver-etcd-client      Nov .., 2027 ..:.. UTC   364d            etcd-ca                 no
```

일반 인증서 **1년**(364d), CA는 10년(9y). 프로젝트 기간에는 만료되지 않는다.

### 3.6 지우기 (중요)

kubeadm은 인증서 · kubeconfig가 **이미 있으면 다시 만들지 않고 그대로 쓴다**. 4장의 `init` 출력을 처음부터 보기 위해 지운다:

```bash
sudo rm -rf /etc/kubernetes/pki /etc/kubernetes/*.conf
sudo ls -R /etc/kubernetes
```

**이렇게 보이면 성공**:

```txt
/etc/kubernetes:
manifests

/etc/kubernetes/manifests:
```

빈 `manifests`만 남았다.

---

## 4. kubeadm init

**[rocky@cp ~/k8s]$**

```bash
sudo kubeadm init --config kubeadm-config.yaml | tee kubeadm-init.log
```

`tee`는 화면에 보여 주면서 같은 내용을 `kubeadm-init.log`에도 저장한다 (5장에서 join 명령을 꺼낸다). **2 ~ 3분** 걸린다 (대부분 Control Plane 이미지 내려받기). `[wait-control-plane]` 근처에서 한동안 멈춰 있어도 정상이다 (최대 4분 기다림).

**이렇게 보이면 성공** (중간 생략):

```txt
[init] Using Kubernetes version: v1.36.5
[preflight] Running pre-flight checks
	[WARNING SystemVerification]: kernel release 5.14.0-...el9_x.x86_64 is unsupported. ...
[preflight] Pulling images required for setting up a Kubernetes cluster
...
[certs] Generating "ca" certificate and key
...
[kubeconfig] Writing "admin.conf" kubeconfig file
...
[etcd] Creating static Pod manifest for local etcd in "/etc/kubernetes/manifests"
[control-plane] Creating static Pod manifest for "kube-apiserver"
[control-plane] Creating static Pod manifest for "kube-controller-manager"
[control-plane] Creating static Pod manifest for "kube-scheduler"
[kubelet-start] Starting the kubelet
[wait-control-plane] Waiting for the kubelet to boot up the control plane as static Pods from directory "/etc/kubernetes/manifests"
[control-plane-check] kube-apiserver is healthy after ...
[upload-config] Storing the configuration used in ConfigMap "kubeadm-config" in the "kube-system" Namespace
[mark-control-plane] Marking the node cp as control-plane by adding the taints [node-role.kubernetes.io/control-plane:NoSchedule]
[bootstrap-token] Using token: xxxxxx.xxxxxxxxxxxxxxxx
...
[addons] Applied essential addon: CoreDNS
[addons] Applied essential addon: kube-proxy

Your Kubernetes control-plane has initialized successfully!
...
kubeadm join 192.168.56.10:6443 --token xxxxxx.xxxxxxxxxxxxxxxx \
	--discovery-token-ca-cert-hash sha256:xxxxxxxx...
```

**`Your Kubernetes control-plane has initialized successfully!`** 와 맨 끝의 **`kubeadm join 192.168.56.10:6443 ...`**.

| 출력 | 1장의 묶음 | 뜻 |
| --- | --- | --- |
| `[preflight]` + `WARNING ... kernel release ... unsupported` | ① 사전 검사 | Rocky 9 커널(5.14)이 kubeadm의 검사 목록에 없어서 나오는 **경고**. 오류가 아니라 계속 진행된다 |
| `[certs]` · `[kubeconfig]` | ② 신뢰 구조 | 3장에서 본 것과 같은 파일을 다시 만든다 |
| `[etcd]` · `[control-plane]` · `[kubelet-start]` · `[wait-control-plane]` | ③ Control Plane 기동 | manifest 4개를 쓰고 kubelet을 다시 시작 → kubelet이 그걸 보고 Control Plane을 띄운다 |
| `[upload-config]` · `[mark-control-plane]` · `[bootstrap-token]` | ④ 클러스터 등록 | 설정 보관, cp에 `control-plane` taint, 조인 토큰 |
| `[addons]` · 안내문 | ⑤ 애드온 · 조인 안내 | CoreDNS · kube-proxy 배포, join 명령 출력 |

> `[ERROR ...]`로 멈추면 → P1 · P2.

---

## 5. join 명령 보관

join 명령에는 **토큰**(24시간 뒤 만료)과 **CA 인증서 해시**가 들어 있다. 3.3에서 worker를 붙일 때 쓴다. 비밀값이므로 레포가 아니라 **WSL의 `~/.iot-step3/`** 에 둔다.

`exit`로 WSL에 나와서:

**WSL**:

```bash
ssh cp "grep -A1 '^kubeadm join' ~/k8s/kubeadm-init.log" > ~/.iot-step3/join-command.txt
chmod 600 ~/.iot-step3/join-command.txt
cat ~/.iot-step3/join-command.txt
```

**이렇게 보이면 성공**:

```txt
kubeadm join 192.168.56.10:6443 --token xxxxxx.xxxxxxxxxxxxxxxx \
	--discovery-token-ca-cert-hash sha256:xxxxxxxx...
```

> `.gitignore`에 `join-command*`가 있어 실수로 레포에 넣어도 올라가지 않는다.<br />
> 24시간이 지나 토큰이 만료되면 3.3에서 `kubeadm token create --print-join-command`로 새로 만든다.

다시 cp로 들어간다:

```bash
ssh cp
cd ~/k8s
```

---

## 6. 노드에서 Control Plane 확인 (kubectl 없이)

apiserver를 거치지 않고, kubelet과 containerd에게 직접 물어본다. apiserver가 죽었을 때도 쓰는 방법이다.

### 6.1 kubelet

**[rocky@cp ~/k8s]$**

```bash
systemctl is-active kubelet
sudo grep staticPodPath /var/lib/kubelet/config.yaml
```

**이렇게 보이면 성공**:

```txt
active
staticPodPath: /etc/kubernetes/manifests
```

3.1에서 `activating`(설정 파일 없음)이던 kubelet이 **`active`**. `init`이 써 준 설정 파일을 읽고, `/etc/kubernetes/manifests` 디렉터리를 계속 지켜본다.

### 6.2 컨테이너 (crictl)

```bash
sudo crictl ps
```

**이렇게 보이면 성공** (순서 · ID는 다름):

```txt
CONTAINER     IMAGE          CREATED        STATE   NAME                    ATTEMPT POD ID        POD                        NAMESPACE
xxxxxxxxxxxxx xxxxxxxxxxxxx  .. seconds ago Running kube-proxy              0       xxxxxxxxxxxxx kube-proxy-xxxxx           kube-system
xxxxxxxxxxxxx xxxxxxxxxxxxx  .. seconds ago Running etcd                    0       xxxxxxxxxxxxx etcd-cp                    kube-system
xxxxxxxxxxxxx xxxxxxxxxxxxx  .. seconds ago Running kube-apiserver          0       xxxxxxxxxxxxx kube-apiserver-cp          kube-system
xxxxxxxxxxxxx xxxxxxxxxxxxx  .. seconds ago Running kube-controller-manager 0       xxxxxxxxxxxxx kube-controller-manager-cp kube-system
xxxxxxxxxxxxx xxxxxxxxxxxxx  .. seconds ago Running kube-scheduler          0       xxxxxxxxxxxxx kube-scheduler-cp          kube-system
```

Control Plane **4개 + kube-proxy**가 `Running`. **CoreDNS는 없다** (8장에서 이유를 본다).

### 6.3 만들어진 파일

```bash
sudo ls /etc/kubernetes /etc/kubernetes/manifests
```

```txt
/etc/kubernetes:
admin.conf  controller-manager.conf  kubelet.conf  manifests  pki  scheduler.conf  super-admin.conf

/etc/kubernetes/manifests:
etcd.yaml  kube-apiserver.yaml  kube-controller-manager.yaml  kube-scheduler.yaml
```

### 6.4 apiserver manifest: 3장의 인증서가 어디에 쓰이나

```bash
sudo grep -E -- '--(advertise-address|client-ca-file|tls-cert-file|etcd-(cafile|certfile|servers)|authorization-mode|service-account-key-file|service-cluster-ip-range)=|image:|hostNetwork' /etc/kubernetes/manifests/kube-apiserver.yaml
```

**이렇게 보이면 성공**:

```txt
    - --advertise-address=192.168.56.10
    - --authorization-mode=Node,RBAC
    - --client-ca-file=/etc/kubernetes/pki/ca.crt
    - --etcd-cafile=/etc/kubernetes/pki/etcd/ca.crt
    - --etcd-certfile=/etc/kubernetes/pki/apiserver-etcd-client.crt
    - --etcd-servers=https://127.0.0.1:2379
    - --service-account-key-file=/etc/kubernetes/pki/sa.pub
    - --service-cluster-ip-range=10.96.0.0/12
    - --tls-cert-file=/etc/kubernetes/pki/apiserver.crt
    image: registry.k8s.io/kube-apiserver:v1.36.5
  hostNetwork: true
```

| 옵션 | 뜻 |
| --- | --- |
| `--advertise-address` · `--service-cluster-ip-range` | 2장 설정 파일의 값 |
| `--tls-cert-file` | 3.2에서 본 apiserver 서버 인증서 |
| `--client-ca-file` | 클라이언트 인증서(관리자 · kubelet)를 검증할 클러스터 CA |
| `--etcd-*` | 3.3의 etcd CA와 apiserver 전용 etcd 인증서로, 같은 노드의 etcd(127.0.0.1:2379)에 붙는다 |
| `--authorization-mode=Node,RBAC` | 3.4에서 본 "인가" 단계 |
| `hostNetwork: true` | 노드의 네트워크를 그대로 쓴다 → 네트워크 플러그인 없이도 뜬다 |

### 6.5 manifest를 치우면 멈춘다

kubelet은 manifest 디렉터리를 20초쯤마다 다시 읽는다. 스케줄러로 확인한다:

```bash
sudo mv /etc/kubernetes/manifests/kube-scheduler.yaml /tmp/
sleep 30; sudo crictl ps --name kube-scheduler
sudo mv /tmp/kube-scheduler.yaml /etc/kubernetes/manifests/
sleep 30; sudo crictl ps --name kube-scheduler
```

**이렇게 보이면 성공**: 첫 `crictl`은 **제목 줄만**(컨테이너 없음), 두 번째는 **새 컨테이너 ID로 `Running`**.

Control Plane을 바꾸거나 멈추는 수단은 **manifest 파일**이다 (`kubectl`이 아님).

---

## 7. kubectl 접속

`init` 안내문대로 관리자 kubeconfig(**`admin.conf`**, `super-admin.conf` 아님)를 내 홈으로 복사한다:

**[rocky@cp ~/k8s]$**

```bash
mkdir -p $HOME/.kube
sudo cp -i /etc/kubernetes/admin.conf $HOME/.kube/config
sudo chown $(id -u):$(id -g) $HOME/.kube/config
kubectl get nodes -o wide
```

**이렇게 보이면 성공**:

```txt
NAME   STATUS     ROLES           AGE   VERSION   INTERNAL-IP     EXTERNAL-IP   OS-IMAGE                      KERNEL-VERSION   CONTAINER-RUNTIME
cp     NotReady   control-plane   1m    v1.36.5   192.168.56.10   <none>        Rocky Linux 9.x (Blue Onyx)   5.14.0-...       containerd://2.x.x
```

- **`INTERNAL-IP 192.168.56.10`** = 3.1의 `--node-ip`
- **`ROLES control-plane`** = `[mark-control-plane]`이 붙인 label
- **`STATUS NotReady`** = 네트워크 플러그인이 없어서 (정상, 3.4에서 Ready)

> 이제부터 `kubectl`은 **cp 안에서** 쓴다 (step3 결정). WSL에서 `ssh cp kubectl get nodes`처럼 한 줄로 불러도 된다.

---

## 8. 구축 직후 상태 기록

3.4(Calico) 뒤에 **같은 명령**으로 비교할 기준을 남긴다.

### 8.1 노드: Ready만 False, taint 2개

```bash
kubectl describe node cp | grep -A3 '^Taints'
kubectl get node cp -o jsonpath='{range .status.conditions[*]}{.type}={.status} {end}{"\n"}'
kubectl get node cp -o jsonpath='{.status.conditions[?(@.type=="Ready")].message}{"\n"}'
```

**이렇게 보이면 성공**:

```txt
Taints:             node-role.kubernetes.io/control-plane:NoSchedule
                    node.kubernetes.io/not-ready:NoSchedule
Unschedulable:      false
Lease:
MemoryPressure=False DiskPressure=False PIDPressure=False Ready=False
container runtime network not ready: NetworkReady=false reason:NetworkPluginNotReady message:Network plugin returns error: cni plugin not initialized
```

| 보이는 것 | 뜻 |
| --- | --- |
| `MemoryPressure` · `DiskPressure` · `PIDPressure` = `False` | 자원 압박 없음 (정상) |
| **`Ready=False`** · `cni plugin not initialized` | 네트워크 플러그인 없음 → 3.4 |
| taint `control-plane:NoSchedule` | cp에는 일반 앱 Pod를 놓지 않는다 (worker 2대에만) |
| taint `not-ready:NoSchedule` | NotReady 동안 붙는다. Ready가 되면 자동으로 빠진다 |

### 8.2 시스템 Pod: CoreDNS만 Pending

```bash
kubectl get pods -n kube-system -o wide
```

**이렇게 보이면 성공**:

```txt
NAME                         READY   STATUS    RESTARTS   AGE   IP              NODE     ...
coredns-xxxxxxxxxx-xxxxx     0/1     Pending   0          2m    <none>          <none>   ...
coredns-xxxxxxxxxx-xxxxx     0/1     Pending   0          2m    <none>          <none>   ...
etcd-cp                      1/1     Running   0          2m    192.168.56.10   cp       ...
kube-apiserver-cp            1/1     Running   0          2m    192.168.56.10   cp       ...
kube-controller-manager-cp   1/1     Running   0          2m    192.168.56.10   cp       ...
kube-proxy-xxxxx             1/1     Running   0          2m    192.168.56.10   cp       ...
kube-scheduler-cp            1/1     Running   0          2m    192.168.56.10   cp       ...
```

`Running`인 Pod는 모두 IP가 **노드 IP(192.168.56.10)** 다 = 노드의 네트워크(`hostNetwork`)를 쓴다. CoreDNS는 Pod 네트워크가 필요해서 **`Pending`**, `NODE <none>`. 이유:

```bash
kubectl describe pod -n kube-system -l k8s-app=kube-dns | grep -A2 'Events:' | tail -1
```

```txt
  Warning  FailedScheduling  ...  default-scheduler  0/1 nodes are available: 1 node(s) had untolerated taint(s). ...
```

CoreDNS는 `control-plane` taint는 견디지만 **`not-ready` taint는 못 견딘다** → 놓일 노드가 없다. 8.1 · 8.2의 원인은 하나(네트워크 플러그인 없음)다.

### 8.3 누가 관리하나: static Pod vs DaemonSet

```bash
for p in kube-apiserver-cp $(kubectl get pod -n kube-system -l k8s-app=kube-proxy -o name | cut -d/ -f2); do
  printf '%-22s ' $p; kubectl get pod -n kube-system $p -o jsonpath='{.metadata.ownerReferences[0].kind}/{.metadata.ownerReferences[0].name}{"\n"}'
done
```

**이렇게 보이면 성공**:

```txt
kube-apiserver-cp      Node/cp
kube-proxy-xxxxx       DaemonSet/kube-proxy
```

| Pod | 관리 주체 | 특징 |
| --- | --- | --- |
| `etcd-cp` · `kube-apiserver-cp` 등 | **노드 cp의 kubelet** (manifest 파일) = static Pod | 이름 끝이 노드 이름. `kubectl`에 보이는 건 "거울(mirror Pod)" |
| `kube-proxy-xxxxx` | **DaemonSet** | 노드마다 하나. 3.3에서 worker가 붙으면 worker에도 생긴다 |
| `coredns-xxxxx` | Deployment | 3.4 뒤 배치된다 |

거울은 지워도 진짜는 멈추지 않는다:

```bash
kubectl delete pod -n kube-system kube-apiserver-cp
sudo crictl ps --name kube-apiserver
sleep 10; kubectl get pod -n kube-system kube-apiserver-cp
```

**이렇게 보이면 성공**: `crictl`의 kube-apiserver 컨테이너는 **CREATED가 몇 분 전 그대로**(멈춘 적 없음), Pod는 잠시 뒤 다시 `1/1 Running`(AGE만 짧아짐).

---

## 9. cp 서빙 인증서 CSR 승인

kubelet은 apiserver에 붙는 **클라이언트**이면서, 10250 포트로 요청을 받는 **서버**이기도 하다 (`kubectl logs` · `exec`, 3.10의 metrics-server가 여기로 온다). 그때 내미는 인증서가 **서빙 인증서**다. `serverTLSBootstrap: true`라서 kubelet이 이 인증서를 클러스터에 **요청(CSR)** 했고, 이 요청은 **자동 승인되지 않는다**.

### 9.1 CSR 보기

**[rocky@cp ~/k8s]$**

```bash
kubectl get csr
```

**이렇게 보이면 성공**:

```txt
NAME        AGE   SIGNERNAME                                    REQUESTOR        REQUESTEDDURATION   CONDITION
csr-xxxxx   3m    kubernetes.io/kube-apiserver-client-kubelet   system:node:cp   <none>              Approved,Issued
csr-xxxxx   3m    kubernetes.io/kubelet-serving                 system:node:cp   <none>              Pending
csr-xxxxx   2m    kubernetes.io/kubelet-serving                 system:node:cp   <none>              Pending
```

| SIGNERNAME | 무엇 | 상태 |
| --- | --- | --- |
| `kube-apiserver-client-kubelet` | kubelet → apiserver **클라이언트** 인증서 | 자동 승인 (`Approved,Issued`) |
| **`kubelet-serving`** | kubelet **서빙** 인증서 (10250) | **`Pending`** (사람이 승인). 기다리며 다시 요청해서 여러 건일 수 있다 |

승인 전에는 kubelet이 10250에 내밀 인증서가 없다:

```bash
sudo ls /var/lib/kubelet/pki/
```

```txt
kubelet-client-2026-11-..-..-..-...pem  kubelet-client-current.pem
```

`kubelet-server-*`가 **없다**.

### 9.2 승인

요청자가 정말 우리 노드(`system:node:cp`)인지 확인했으므로 승인한다:

```bash
kubectl get csr --field-selector spec.signerName=kubernetes.io/kubelet-serving -o name | xargs kubectl certificate approve
sleep 5
kubectl get csr
sudo ls /var/lib/kubelet/pki/
```

**이렇게 보이면 성공**:

```txt
certificatesigningrequest.certificates.k8s.io/csr-xxxxx approved
certificatesigningrequest.certificates.k8s.io/csr-xxxxx approved
NAME        AGE   SIGNERNAME                                    REQUESTOR        ...   CONDITION
csr-xxxxx   4m    kubernetes.io/kube-apiserver-client-kubelet   system:node:cp   ...   Approved,Issued
csr-xxxxx   4m    kubernetes.io/kubelet-serving                 system:node:cp   ...   Approved,Issued
csr-xxxxx   3m    kubernetes.io/kubelet-serving                 system:node:cp   ...   Approved,Issued
kubelet-client-...pem  kubelet-client-current.pem  kubelet-server-2026-11-...pem  kubelet-server-current.pem
```

모두 **`Approved,Issued`**, **`kubelet-server-current.pem`** 이 생겼다.

### 9.3 10250이 클러스터 CA 인증서를 내미는지

```bash
echo | openssl s_client -connect 192.168.56.10:10250 2>/dev/null | openssl x509 -noout -subject -issuer
kubectl logs -n kube-system etcd-cp --tail 1
```

**이렇게 보이면 성공**:

```txt
subject=O=system:nodes, CN=system:node:cp
issuer=CN=kubernetes
{"level":"info","ts":"...","caller":"...","msg":"..."}
```

**`issuer=CN=kubernetes`** = 클러스터 CA가 서명했다 (기본값이었다면 kubelet이 스스로 서명한 인증서). `kubectl logs`도 apiserver → kubelet(10250)을 거쳐 된다.

> worker 2대의 서빙 CSR은 3.3에서 조인한 뒤 같은 방법으로 승인한다.<br />
> 서빙 인증서는 1년마다 갱신되고, 그때마다 새 CSR이 `Pending`으로 생긴다. metrics-server가 갑자기 안 되면 `kubectl get csr`부터 본다.

`exit`로 WSL에 나온다.

---

## 10. 다시 켜도 그대로인지 · 스냅샷 (선택)

정지 → 기동 후에도 kubelet이 manifest를 읽어 Control Plane을 다시 띄우는지 본다.

**WSL**:

```bash
cd ~/iot-cloud/iot-app
bash infra/step3/ec2/stop-cluster.sh
bash infra/step3/ec2/snapshot-cluster.sh save ch02-done   # 선택: 3.3에서 크게 망가지면 여기로
bash infra/step3/ec2/start-cluster.sh
sleep 60
ssh cp kubectl get pods -n kube-system
```

**이렇게 보이면 성공**:

```txt
NAME                         READY   STATUS    RESTARTS      AGE
coredns-xxxxxxxxxx-xxxxx     0/1     Pending   0             ..m
coredns-xxxxxxxxxx-xxxxx     0/1     Pending   0             ..m
etcd-cp                      1/1     Running   1 (..s ago)   ..m
kube-apiserver-cp            1/1     Running   1 (..s ago)   ..m
kube-controller-manager-cp   1/1     Running   1 (..s ago)   ..m
kube-proxy-xxxxx             1/1     Running   1 (..s ago)   ..m
kube-scheduler-cp            1/1     Running   1 (..s ago)   ..m
```

**`RESTARTS 1`** 로 늘었을 뿐 상태는 정지 전과 같다. 공인 IP가 바뀌어도 클러스터는 사설 IP(`192.168.56.10`)만 쓰므로 영향이 없다.

> 기동 직후 1분 안에는 `The connection to the server 192.168.56.10:6443 was refused`가 나올 수 있다 (apiserver가 아직 뜨는 중). 30초 뒤 다시.<br />
> 스냅샷은 지울 때까지 요금이 나간다 (`snapshot-cluster.sh list` · `delete ch02-done`).

---

## 11. 문제 해결

#### P1. `[ERROR FileAvailable--etc-kubernetes-manifests-...]: ... already exists` / `[ERROR Port-6443]: Port 6443 is in use`

`init`을 이미 한 번 했다 (또는 3장 지우기를 빠뜨림). 처음부터 다시:

```bash
sudo kubeadm reset -f
sudo rm -rf /etc/cni/net.d $HOME/.kube ~/k8s/kubeadm-init.log
sudo systemctl restart containerd kubelet
```

그 뒤 4장부터. (`reset`은 Control Plane · 인증서 · etcd 데이터를 지운다. 3.1의 노드 준비는 그대로 남는다.)

#### P2. `[ERROR CRI]: container runtime is not running` / `[ERROR Swap]` / `[ERROR FileContent--proc-sys-net-ipv4-ip_forward]`

3.1의 해당 단계가 안 됐다. `[ERROR CRI]` → 3.1 P6, `[ERROR Swap]` → 3.1 P3, `ip_forward` → 3.1 7장.

#### P3. `[WARNING SystemVerification]: kernel release ... is unsupported`

**경고라서 무시한다.** Rocky 9 커널(5.14)이 kubeadm의 검사 목록에 없어서 나온다. 설치는 계속된다.

#### P4. `[wait-control-plane]` / `[control-plane-check]`에서 4분 뒤 `timed out`

```bash
sudo crictl ps -a | grep -E 'etcd|apiserver'
sudo journalctl -u kubelet --no-pager -n 30
```

- 컨테이너가 계속 `Exited` → `sudo crictl logs {컨테이너 ID}`로 이유를 본다.
- kubelet 로그에 `cgroup` · `systemd` 관련 → containerd의 `SystemdCgroup = true` 확인 (3.1 8.3).
- t3.medium(4GB)에서 메모리 부족은 드물다. `free -m`으로 확인.

고친 뒤 P1의 `reset`부터.

#### P5. `kubeadm config validate`에서 `unknown field` / `error converting YAML`

복사한 파일이 깨졌다 (들여쓰기). WSL에서 2.2의 `scp`를 다시.

#### P6. `kubectl` → `The connection to the server localhost:8080 was refused`

`~/.kube/config`가 없다 → 7장의 3줄. `sudo kubectl`로 실행하면 root의 홈을 봐서 같은 오류가 난다 (`sudo` 없이).

#### P7. `kubectl` → `Unable to connect to the server: x509: certificate signed by unknown authority`

`init`을 다시 한 뒤 예전 `~/.kube/config`가 남아 있다 (CA가 바뀜). 7장의 `cp`를 다시 (`-i`가 덮어쓸지 물으면 `y`).

#### P8. 5장 `join-command.txt`가 비어 있음

`kubeadm-init.log`가 없거나(`tee`를 빠뜨림) 위치가 다르다. cp에서 새 토큰으로 만든다:

```bash
ssh cp 'sudo kubeadm token create --print-join-command' > ~/.iot-step3/join-command.txt
```

#### P9. 9.2 뒤에도 `kubelet-server-current.pem`이 없음

승인 후 CSR이 또 생겼을 수 있다 (`kubectl get csr`에 새 `Pending`). 9.2의 승인 명령을 다시 한 번.

#### P10. 9.3 `kubectl logs` → `remote error: tls: internal error`

서빙 인증서가 아직 없다 (CSR 미승인) → 9.2.

---

## 12. 결과 요약

### 완료 기준

| 확인 | 기준 | 어디서 |
| --- | --- | --- |
| init | `Your Kubernetes control-plane has initialized successfully!` | 4장 |
| join 명령 | `~/.iot-step3/join-command.txt` (권한 600) | 5장 |
| Control Plane | static Pod 4개 + kube-proxy `Running` (`crictl` · `kubectl` 둘 다) | 6.2 · 8.2 |
| kubectl | `kubectl get nodes` → `cp NotReady control-plane v1.36.5 192.168.56.10` | 7장 |
| 기록 | `Ready=False`(cni plugin not initialized), taint 2개, CoreDNS `Pending` | 8장 |
| 서빙 인증서 | cp의 `kubelet-serving` CSR `Approved,Issued`, 10250 `issuer=CN=kubernetes` | 9장 |
| 재기동 | 정지 · 기동 후 같은 상태 (`RESTARTS 1`) | 10장 |

### 클러스터 상태 (시작 → 끝)

| 항목 | 시작 (3.1 끝) | 끝 (3.2) |
| --- | --- | --- |
| Control Plane | 없음 | cp에 etcd · apiserver · controller-manager · scheduler (static Pod) |
| kubelet (cp) | `activating` (설정 파일 없음) | `active` |
| 노드 | 없음 | cp 1대 `NotReady` (taint `control-plane` · `not-ready`) |
| 애드온 | 없음 | kube-proxy `Running`, CoreDNS `Pending` |
| kubectl | 없음 | cp의 `~/.kube/config` (`admin.conf`) |
| CSR | 없음 | cp 서빙 인증서 승인 |
| join 명령 | 없음 | WSL `~/.iot-step3/join-command.txt` (24시간 유효) |
| worker | 준비 끝 | 변화 없음 (3.3에서 조인) |
| 스냅샷 (선택) | `clean` | `ch02-done` |

### 실제 실행 결과 (실행 후 채움)

| 항목 | 결과 |
| --- | --- |
| 실행 날짜 | |
| `kubeadm init` 걸린 시간 | |
| preflight 경고 | |
| `kubectl get nodes -o wide` | |
| CSR 승인 수 | |

다음 단계: **3.3 worker 노드 조인** (`join-command.txt`로 worker 2대 조인, 서빙 CSR 승인).
