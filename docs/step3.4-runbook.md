# step3.4 따라 하기: Pod 네트워크 (Calico)

step3.2 · 3.3에서 기록해 둔 **노드 `NotReady` · CoreDNS `Pending`** 의 원인을 노드 안에서 따라가 확인하고, 네트워크 플러그인 **Calico**를 설치해 클러스터를 정상 상태로 바꾼다. 이 단계가 끝나면 노드 3대가 **Ready**가 되고, 서로 다른 노드의 Pod가 Pod IP로 직접 통신한다.

| 이번에 하는 것 | 결과 |
| --- | --- |
| NotReady의 원인 따라가기 | kubelet → containerd → `/etc/cni/net.d`가 비어 있음 |
| Pod 대역이 어디로 이어지는지 확인 | `podSubnet 10.244.0.0/16` → controller-manager · 노드 · kube-proxy |
| Calico manifest 준비 (`infra/step3/node/calico.yaml`) | 원본 v3.33.1에서 두 곳만 바꿈 |
| `kubectl apply` · 상태 전환 관찰 | 노드 3대 `Ready`, CoreDNS `Running` |
| 설치 결과 확인 | CNI 설정 · taint · IP pool · 노드 경로(tunl0) |
| 노드 간 Pod 통신 · 클러스터 DNS | worker1 Pod → worker2 Pod ping, `nslookup` |
| 정지 · 기동 후 복귀 | Calico · CoreDNS가 같은 이름으로 다시 실행 |

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다.
- 상자 위에 **어디서 실행하는지**(`WSL` · `[rocky@cp ~]$` · `[rocky@worker1 ~]$`)를 적었다.
- 상자마다 **"이렇게 보이면 성공"** 출력이 있다. 다르면 9. 문제 해결에서 같은 증상을 찾는다.

> **이 문서의 출력은 아직 실제 결과가 아니다.** 참고 강의 "Kubernetes Core" 04-01 ~ 04-03의 출력 예(로컬 VM · arm64 · 인터페이스 2개)를 EC2(인터페이스 1개)에 맞게 옮긴 것이다. 실제로 실행한 뒤 화면 그림과 함께 바꿔 넣는다.<br />
> 시간 · Pod 이름 끝부분 · Pod IP 블록(`10.244.x.x`) · `cali...` 인터페이스 이름은 내 화면과 다르다. **굵은 글자**가 같으면 성공이다.

---

## 목차

- 0. 시작 전에
- 1. 왜 하나 (NotReady의 원인 따라가기)
- 2. Pod 네트워크의 조건과 Pod 대역
- 3. Calico manifest 준비
- 4. 설치
- 5. 상태 전환 관찰
- 6. 설치 결과 확인
- 7. 서로 다른 노드의 Pod 통신 · 클러스터 DNS
- 8. 정지 · 기동 후 복귀 · 스냅샷 (선택)
- 9. 문제 해결
- 10. 결과 요약

---

## 0. 시작 전에

| 항목 | 확인 (WSL) | 이렇게 나오면 됨 |
| --- | --- | --- |
| step3.3 완료 | `ssh cp kubectl get nodes` | `cp` · `worker1` · `worker2` 3줄, 모두 `NotReady` |
| 서빙 인증서 | `ssh cp "kubectl get csr \| grep -c Pending"` | `0` (있으면 3.3 5장처럼 요청자 확인 후 승인) |
| 최신 코드 | `cd ~/iot-cloud/iot-app && git pull && ls infra/step3/node/` | `calico.yaml  kubeadm-config.yaml  prepare-node.sh` |

노드가 꺼져 있으면 먼저 `bash infra/step3/ec2/start-cluster.sh`.

---

## 1. 왜 하나 (NotReady의 원인 따라가기)

3.2 · 3.3에서 세 가지 상태를 **기록만** 하고 넘겼다. 같은 명령으로 다시 본다.

**WSL**:

```bash
ssh cp
```

**[rocky@cp ~]$**

```bash
kubectl get nodes
kubectl get pods -n kube-system -o wide
```

**이렇게 보이면 성공**:

```txt
NAME      STATUS     ROLES           AGE   VERSION
cp        NotReady   control-plane   ..d   v1.36.5
worker1   NotReady   <none>          ..h   v1.36.5
worker2   NotReady   <none>          ..h   v1.36.5
NAME                         READY   STATUS    RESTARTS   AGE   IP              NODE      ...
coredns-xxxxxxxxxx-xxxxx     0/1     Pending   0          ..d   <none>          <none>    ...
coredns-xxxxxxxxxx-xxxxx     0/1     Pending   0          ..d   <none>          <none>    ...
etcd-cp                      1/1     Running   . (..)     ..d   192.168.56.10   cp        ...
...
kube-proxy-xxxxx             1/1     Running   . (..)     ..h   192.168.56.11   worker1   ...
...
```

| 관찰 | 상태 |
| --- | --- |
| 노드 | 3대 모두 **`NotReady`** |
| CoreDNS | 2개 모두 **`Pending`**, 놓인 노드 없음 |
| kube-proxy · Control Plane | 모두 `Running`, **IP가 노드 주소와 같다** |

세 가지가 **하나의 원인**에서 나온다는 것을 아래에서 따라간다.

### 1.1 노드의 Ready 조건

```bash
kubectl describe node worker1 | grep -E "^  Ready"
```

**이렇게 보이면 성공**:

```txt
  Ready            False   ...   KubeletNotReady   container runtime network not ready: NetworkReady=false reason:NetworkPluginNotReady message:Network plugin returns error: cni plugin not initialized
```

`Ready False`, 메시지가 **`container runtime network not ready`** 로 시작한다 = kubelet 자신의 문제가 아니라 **컨테이너 런타임(containerd)이 보고한 네트워크 상태**를 옮긴 것이다.

### 1.2 containerd의 네트워크 상태

`exit`로 나와서 worker1에서 containerd에게 직접 묻는다.

**WSL**:

```bash
ssh worker1 "sudo crictl info | grep -A12 '\"conditions\"'"
ssh worker1 "sudo crictl info | grep lastCNILoadStatus"
```

**이렇게 보이면 성공**:

```txt
    "conditions": [
      {
        "message": "",
        "reason": "",
        "status": true,
        "type": "RuntimeReady"
      },
      {
        "message": "Network plugin returns error: cni plugin not initialized",
        "reason": "NetworkPluginNotReady",
        "status": false,
        "type": "NetworkReady"
      },
  "lastCNILoadStatus": "cni config load failed: no network config found in /etc/cni/net.d: cni plugin not initialized: failed to load cni config",
```

| 조건 | 값 | 뜻 |
| --- | --- | --- |
| `RuntimeReady` | `true` | 컨테이너를 실행할 준비는 됐다 |
| **`NetworkReady`** | **`false`** | Pod 네트워크를 만들 준비가 안 됐다 → kubelet이 노드를 `NotReady`로 보고 |

이유는 **`no network config found in /etc/cni/net.d`**.

### 1.3 CNI 설정 경로

```bash
ssh worker1 "sudo grep -A3 '\.cni\]' /etc/containerd/config.toml; ls /etc/cni/net.d; ls /opt/cni/bin"
```

**이렇게 보이면 성공**:

```txt
    [plugins.'io.containerd.cri.v1.runtime'.cni]
      bin_dirs = ['/opt/cni/bin']
      conf_dir = '/etc/cni/net.d'
      max_conf_num = 1
bandwidth  bridge  dhcp  dummy  firewall  host-device  host-local  ipvlan  LICENSE  loopback  macvlan  portmap  ptp  README.md  sbr  static  tap  tuning  vlan  vrf
```

| 경로 | 지금 | 뜻 |
| --- | --- | --- |
| `/etc/cni/net.d` | **비어 있음** (`ls` 출력 없음) | 어떤 플러그인으로 Pod 네트워크를 만들지 정하는 **설정 파일** |
| `/opt/cni/bin` | 실행 파일 있음 | 3.1에서 kubelet과 함께 깔린 `kubernetes-cni` 패키지의 기본 플러그인 |

실행 파일은 있지만 **어떻게 조합할지(설정)가 없다** → Pod 네트워크를 못 만든다.

### 1.4 판정이 전달되는 순서

```txt
/etc/cni/net.d ─①─▶ containerd ─②NetworkReady─▶ kubelet ─③Ready 조건─▶ apiserver
                      controller-manager ─④not-ready taint 제거─▶ apiserver
                      scheduler ─⑤Pod 배치─▶ apiserver
```

| 관찰 | 원인 |
| --- | --- |
| 노드 `NotReady` | ①의 설정 파일이 없어 containerd가 `NetworkReady=false` |
| CoreDNS `Pending` | 노드가 `NotReady`라 `not-ready` taint가 있어 못 놓인다 (놓여도 Pod IP를 줄 플러그인이 없다) |
| kube-proxy · Control Plane `Running` | **`hostNetwork: true`** 라 노드 네트워크를 그대로 쓴다 → Pod 네트워크가 필요 없다 |

`hostNetwork`를 확인한다:

```bash
ssh cp "kubectl get pod -n kube-system -l k8s-app=kube-proxy -o jsonpath='{.items[0].spec.hostNetwork}{\"\n\"}'"
ssh cp "kubectl get pod -n kube-system -l k8s-app=kube-dns -o jsonpath='{.items[0].spec.hostNetwork}{\"\n\"}'"
```

**이렇게 보이면 성공**: 첫 줄 **`true`**, 두 번째 줄 **빈 줄** (지정 안 함 = 기본값 `false` → CoreDNS는 자기 Pod IP가 필요하다).

> kubeadm은 CoreDNS · kube-proxy까지만 깔고 네트워크 플러그인은 고르지 않는다. 노드 사이 네트워크가 환경마다 달라서, Kubernetes는 **조건만 정하고 구현은 CNI 플러그인에 맡긴다**. 3.2 `init` 안내문의 `You should now deploy a pod network to the cluster.`가 이 단계다.

---

## 2. Pod 네트워크의 조건과 Pod 대역

### 2.1 Kubernetes가 요구하는 것

| 조건 | 뜻 |
| --- | --- |
| Pod마다 고유 IP | 클러스터 전체에서 겹치지 않는 IP. 한 Pod 안의 컨테이너는 같은 IP · `localhost` 공유 |
| NAT 없는 Pod 간 통신 | 다른 노드의 Pod와도 **Pod IP 그대로** 직접 통신 (step2 Docker의 포트 게시(NAT)와 다름) |
| 노드 ↔ Pod 통신 | kubelet 등 노드 에이전트가 자기 노드의 모든 Pod에 닿는다 |

### 2.2 겹치면 안 되는 세 대역

| 대역 | 값 | 누가 주나 |
| --- | --- | --- |
| 노드 IP | `192.168.56.10 ~ .12` (VPC `192.168.0.0/16`) | kubelet이 노드 주소로 보고 (3.1 `--node-ip`) |
| Service IP | `10.96.0.0/12` | apiserver가 Service를 만들 때 |
| **Pod IP** | **`10.244.0.0/16`** | **네트워크 플러그인**이 Pod를 만들 때 |

### 2.3 podSubnet이 이어지는 곳

3.2 `kubeadm-config.yaml`의 `podSubnet`이 어디까지 이어졌는지 본다.

**WSL**:

```bash
ssh cp
```

**[rocky@cp ~]$**

```bash
kubectl get cm -n kube-system kubeadm-config -o jsonpath='{.data.ClusterConfiguration}' | grep -A3 networking
sudo grep -E 'allocate-node-cidrs|cluster-cidr' /etc/kubernetes/manifests/kube-controller-manager.yaml
kubectl get nodes -o custom-columns=NAME:.metadata.name,POD-CIDR:.spec.podCIDR
kubectl get cm -n kube-system kube-proxy -o jsonpath='{.data.config\.conf}' | grep clusterCIDR
```

**이렇게 보이면 성공**:

```txt
networking:
  dnsDomain: cluster.local
  podSubnet: 10.244.0.0/16
  serviceSubnet: 10.96.0.0/12
    - --allocate-node-cidrs=true
    - --cluster-cidr=10.244.0.0/16
NAME      POD-CIDR
cp        10.244.0.0/24
worker1   10.244.1.0/24
worker2   10.244.2.0/24
clusterCIDR: 10.244.0.0/16
```

| 위치 | 값 | 쓰임 |
| --- | --- | --- |
| `kubeadm-config` ConfigMap | `podSubnet: 10.244.0.0/16` | 3.2에서 지정한 값 |
| controller-manager | `--cluster-cidr` · `--allocate-node-cidrs=true` | Pod 대역을 노드마다 `/24`로 나눠 준다 |
| 노드 객체 | `spec.podCIDR` | 노드가 나눠 받은 범위 |
| kube-proxy | `clusterCIDR` | Service 처리 때 "Pod에서 온 트래픽"인지 구분 |

> 3.3 9장(worker2 제거 · 재조인)을 했으면 worker2가 `10.244.3.0/24`처럼 다음 번호를 받는다. 노드 객체가 새로 만들어졌기 때문이고 문제없다.

**Calico는 이 `spec.podCIDR`을 쓰지 않고 자기 IP pool에서 IP를 준다.** 그래서 IP pool을 **같은 `10.244.0.0/16`** 으로 맞춰야 한다 (다르면 kube-proxy가 아는 Pod 대역과 실제 Pod IP가 어긋난다). Calico manifest의 IP pool 예시 값 `192.168.0.0/16`은 **우리 VPC · 노드 대역과 겹친다** → 3장에서 바꾼다.

### 2.4 노드 사이 전달 방식: 왜 IP-in-IP인가

다른 노드의 Pod로 가는 패킷은 VPC를 건너야 하는데, **VPC는 `10.244.x.x`를 모른다**.

| 방식 | 하는 일 | EC2에서 |
| --- | --- | --- |
| 라우팅 (BGP만) | Pod IP가 찍힌 패킷을 그대로 상대 노드로 보냄 | VPC는 인스턴스에 할당되지 않은 주소(Pod IP)의 패킷을 막는다 (소스/대상 확인). 라우팅 테이블 · 확인 해제가 따로 필요 |
| **오버레이 IP-in-IP** | Pod 패킷을 **노드 주소 패킷으로 감싸서**(IP 프로토콜 4) 보냄 | VPC는 노드 주소만 본다 → **그대로 동작**. 보안 그룹이 같은 그룹 **모든 프로토콜(`-1`)** 을 허용해야 함 (3.0에서 그렇게 만듦) |

Calico manifest 기본값이 `CALICO_IPV4POOL_IPIP=Always` · `VXLAN=Never`이므로 **그대로 쓴다**. 경로 정보는 BGP로 주고받고, 패킷은 IP-in-IP로 감싼다.

> **왜 Calico인가**: NetworkPolicy 지원(Flannel은 미지원), 라우팅 · 오버레이 둘 다 지원, manifest 하나로 설치. 3.11에서 NetworkPolicy를 쓸 때도 그대로 쓴다.

`exit`로 WSL에 나온다.

---

## 3. Calico manifest 준비

### 3.1 무엇을 바꿨나

`infra/step3/node/calico.yaml` = Calico **v3.33.1** 공식 manifest에서 **두 곳**만 바꾼 파일이다 (강의는 v3.33.0, 같은 3.33 버그 수정판). 바꾼 곳에는 `[iot step3]` 주석이 있다.

**WSL**:

```bash
cd ~/iot-cloud/iot-app
grep -n -A1 -E "IP_AUTODETECTION_METHOD|CALICO_IPV4POOL_CIDR|CALICO_IPV4POOL_IPIP|CALICO_IPV4POOL_VXLAN" infra/step3/node/calico.yaml
grep -n "image:" infra/step3/node/calico.yaml | sort -u -k3
```

**이렇게 보이면 성공**:

```txt
13041:            - name: IP_AUTODETECTION_METHOD
13042-              value: "kubernetes-internal-ip"
--
13044:            - name: CALICO_IPV4POOL_IPIP
13045-              value: "Always"
--
13047:            - name: CALICO_IPV4POOL_VXLAN
13048-              value: "Never"
--
13073:            - name: CALICO_IPV4POOL_CIDR
13074-              value: "10.244.0.0/16"
....:          image: quay.io/calico/calico:v3.33.1
....:          image: quay.io/calico/node:v3.33.1
....:          image: quay.io/calico/third-party-cni-plugins:v3.33.1
```

| 환경 변수 | 값 | 원본과의 차이 | 이유 |
| --- | --- | --- | --- |
| **`IP_AUTODETECTION_METHOD`** | **`kubernetes-internal-ip`** | 추가 (원본은 없음 = `first-found`) | 노드 주소를 kubelet의 INTERNAL-IP(`--node-ip`)와 같게 |
| `CALICO_IPV4POOL_IPIP` | `Always` | 원본 그대로 | 2.4 |
| `CALICO_IPV4POOL_VXLAN` | `Never` | 원본 그대로 | 2.4 |
| **`CALICO_IPV4POOL_CIDR`** | **`10.244.0.0/16`** | 주석 해제 + 값 변경 | 2.3. 안 적어도 kubeadm 값을 읽지만, 같다는 걸 파일에 남긴다 |

> **`first-found`(기본값)는 EC2에서 문제가 되나?** 강의 VM은 인터페이스가 2개(NAT `10.0.2.15` · host-only)라 첫 인터페이스의 NAT 주소를 3대가 똑같이 골라 **노드 간 Pod 통신만 조용히 실패**했다. EC2는 **`eth0` 하나**(3.0)라 이 문제가 생기지 않는다. 그래도 kubelet과 Calico가 **같은 기준(노드 INTERNAL-IP)** 으로 주소를 고르게 해, 인터페이스가 늘어도 같은 파일이 동작하게 한다.

원본과 직접 비교하려면 (선택):

```bash
diff <(curl -fsSL https://raw.githubusercontent.com/projectcalico/calico/v3.33.1/manifests/calico.yaml) infra/step3/node/calico.yaml
```

머리 주석 5줄과 위 두 곳만 다르게 나온다.

### 3.2 cp로 복사

```bash
scp infra/step3/node/calico.yaml cp:k8s/
ssh cp 'uname -r; ls /etc/cni/net.d; ls -l ~/k8s/calico.yaml'
```

**이렇게 보이면 성공**:

```txt
5.14.0-741.22.1.el9_9.x86_64
-rw-r--r--. 1 rocky rocky 4..... Nov .. ..:.. /home/rocky/k8s/calico.yaml
```

- 커널 **5.14** = Calico 요구 사항(5.10 이상) 충족.
- `/etc/cni/net.d`는 여전히 비어 있다 (출력 없음).

---

## 4. 설치

**WSL**:

```bash
ssh cp
```

**[rocky@cp ~]$**

```bash
cd ~/k8s
kubectl apply -f calico.yaml
```

**이렇게 보이면 성공** (중간 생략):

```txt
poddisruptionbudget.policy/calico-kube-controllers created
serviceaccount/calico-kube-controllers created
serviceaccount/calico-node created
serviceaccount/calico-cni-plugin created
configmap/calico-config created
customresourcedefinition.apiextensions.k8s.io/bgpconfigurations.crd.projectcalico.org created
...
customresourcedefinition.apiextensions.k8s.io/ippools.crd.projectcalico.org created
...
clusterrolebinding.rbac.authorization.k8s.io/calico-node created
...
daemonset.apps/calico-node created
deployment.apps/calico-kube-controllers created
```

CRD · 권한 객체가 먼저, 마지막에 **`daemonset.apps/calico-node created`** · **`deployment.apps/calico-kube-controllers created`**.

| 구성 요소 | 종류 | 하는 일 |
| --- | --- | --- |
| `calico-node` | DaemonSet (노드마다 1개) | 노드에 CNI 설정 · 실행 파일 설치, 노드 경로 · 정책 규칙 관리 |
| `calico-kube-controllers` | Deployment | 노드 · Namespace 등 Kubernetes 변화를 Calico 설정에 반영 |
| CRD (`ippools...` 등) | CustomResourceDefinition | IP pool · BGP 설정을 Kubernetes 객체로 저장 |

> `Warning: ... metadata.annotations: Too long` 으로 실패하면 → P3.

---

## 5. 상태 전환 관찰

### 5.1 설치 직후

**[rocky@cp ~/k8s]$**

```bash
kubectl get pods -n kube-system -o wide --no-headers | grep -E "calico|coredns"
```

**이렇게 보이면 성공** (적용 직후):

```txt
calico-kube-controllers-xxxxxxxxxx-xxxxx   0/1   Pending    0     7s    <none>          <none>    <none>   <none>
calico-node-xxxxx                          0/1   Init:0/4   0     7s    192.168.56.10   cp        <none>   <none>
calico-node-xxxxx                          0/1   Init:0/4   0     7s    192.168.56.11   worker1   <none>   <none>
calico-node-xxxxx                          0/1   Init:0/4   0     7s    192.168.56.12   worker2   <none>   <none>
coredns-xxxxxxxxxx-xxxxx                   0/1   Pending    0     ..d   <none>          <none>    <none>   <none>
coredns-xxxxxxxxxx-xxxxx                   0/1   Pending    0     ..d   <none>          <none>    <none>   <none>
```

- `calico-node`가 **노드마다 하나**. `Init:0/4` = 초기화 컨테이너 4개 중 끝난 것 0개. 초기화 컨테이너가 노드에 CNI 실행 파일과 설정을 깐다.
- `calico-node`는 `hostNetwork`라 IP가 **노드 주소**다 (Pod 네트워크 없이 뜬다).
- `calico-kube-controllers` · CoreDNS는 아직 `Pending`.

### 5.2 지켜보기

```bash
kubectl get pods -n kube-system -o wide -w | grep --line-buffered -E "calico|coredns"
```

**이렇게 보이면 성공** (1 ~ 3분):

- `calico-node`가 `Init:1/4` → … → `PodInitializing` → `0/1 Running` → **`1/1 Running`** (노드마다 속도가 다름, 이미지를 받는 순서대로)
- CoreDNS · `calico-kube-controllers`가 **`Pending` → `ContainerCreating` → `1/1 Running`**, IP가 **`10.244.x.x`**

3개 노드 모두 `1/1`이 되면 **Ctrl+C**.

> 이미지는 `quay.io`에서 받는다. EC2는 인터넷 대역이 넉넉해 강의(약 6분)보다 빠를 수 있다.

### 5.3 설치 완료

```bash
kubectl get nodes
kubectl get pods -n kube-system -o wide
```

**이렇게 보이면 성공**:

```txt
NAME      STATUS   ROLES           AGE   VERSION
cp        Ready    control-plane   ..d   v1.36.5
worker1   Ready    <none>          ..h   v1.36.5
worker2   Ready    <none>          ..h   v1.36.5
NAME                                       READY   STATUS    RESTARTS   AGE   IP               NODE      ...
calico-kube-controllers-xxxxxxxxxx-xxxxx   1/1     Running   0          ..m   10.244.x.x       cp        ...
calico-node-xxxxx                          1/1     Running   0          ..m   192.168.56.10    cp        ...
calico-node-xxxxx                          1/1     Running   0          ..m   192.168.56.11    worker1   ...
calico-node-xxxxx                          1/1     Running   0          ..m   192.168.56.12    worker2   ...
coredns-xxxxxxxxxx-xxxxx                   1/1     Running   0          ..d   10.244.x.x       cp        ...
coredns-xxxxxxxxxx-xxxxx                   1/1     Running   0          ..d   10.244.x.x       cp        ...
etcd-cp                                    1/1     Running   . (..)     ..d   192.168.56.10    cp        ...
...
```

| 보이는 것 | 뜻 |
| --- | --- |
| 노드 3대 **`Ready`** | containerd가 CNI 설정을 읽었다 |
| CoreDNS · calico-kube-controllers **`Running`**, IP **`10.244.x.x`** | Pod 대역에서 IP를 받았다 |
| CoreDNS의 **AGE가 며칠** | Pod 객체는 3.2 `init` 때 만들어졌고, 놓일 노드가 없어 지금까지 기다렸다 |
| CoreDNS · calico-kube-controllers가 **같은 노드**(위에서는 cp) | 가장 먼저 Ready가 된 노드에 한꺼번에 배치된다. 어느 노드인지는 실행마다 다름. 둘 다 `control-plane` taint를 견디므로 cp에도 놓일 수 있다 |

> CoreDNS는 이름과 달리 Control Plane이 아니라 **Deployment로 배포된 애드온**이다. 다른 Pod는 Service 주소(`10.96.0.10`)로 찾으므로 어느 노드에 있든 같다. cp에 고정되는 것은 static Pod뿐이다.

---

## 6. 설치 결과 확인

3.2 8장 · 3.3 7장에서 기록한 것과 **같은 명령**으로 비교한다.

### 6.1 CNI 설정 (worker1)

**WSL**:

```bash
ssh worker1 "ls /etc/cni/net.d; sudo cat /etc/cni/net.d/10-calico.conflist"
```

**이렇게 보이면 성공**:

```txt
10-calico.conflist
calico-kubeconfig
{
  "name": "k8s-pod-network",
  "cniVersion": "1.0.0",
  "plugins": [
    {
      "type": "calico",
      ...
      "datastore_type": "kubernetes",
      "nodename": "worker1",
      "mtu": 0,
      "ipam": {
          "type": "calico-ipam"
      },
      "policy": {
          "type": "k8s"
      },
      "kubernetes": {
          "kubeconfig": "/etc/cni/net.d/calico-kubeconfig"
      }
    },
    {
      "type": "portmap",
      "snat": true,
      "capabilities": {"portMappings": true}
    }
  ]
}
```

| 항목 | 뜻 |
| --- | --- |
| **`10-calico.conflist`** | 비어 있던 `/etc/cni/net.d`에 Calico 설정이 생김 (calico-node의 초기화 컨테이너가 씀) |
| `calico-kubeconfig` | CNI 플러그인이 apiserver에 붙을 때 쓰는 kubeconfig |
| `"type": "calico"` · `"ipam": calico-ipam` | Pod 네트워크는 calico 플러그인이, IP는 Calico IP 관리 기능이 정한다 |
| `"mtu": 0` | 자동 (6.6에서 실제 값 확인) |

### 6.2 containerd의 네트워크 상태

```bash
ssh worker1 "sudo crictl info | grep -A12 '\"conditions\"' | grep -B3 NetworkReady"
```

**이렇게 보이면 성공**:

```txt
        "message": "",
        "reason": "",
        "status": true,
        "type": "NetworkReady"
```

1.2에서 `false`였던 **`NetworkReady`가 `true`**.

### 6.3 taint

```bash
for n in cp worker1 worker2; do echo "== $n"; ssh cp "kubectl describe node $n | grep -A1 '^Taints'"; done
```

**이렇게 보이면 성공**:

```txt
== cp
Taints:             node-role.kubernetes.io/control-plane:NoSchedule
Unschedulable:      false
== worker1
Taints:             <none>
Unschedulable:      false
== worker2
Taints:             <none>
Unschedulable:      false
```

`not-ready` taint가 **3대 모두에서 빠졌다**. cp에는 `control-plane`만 남아 앱 Pod는 **worker 2대에만** 놓인다. worker는 **`<none>`**.

### 6.4 Calico가 고른 노드 주소

```bash
ssh cp "kubectl get nodes -o custom-columns=NAME:.metadata.name,CALICO-IP:.metadata.annotations.projectcalico\\\\.org/IPv4Address,TUNNEL:.metadata.annotations.projectcalico\\\\.org/IPv4IPIPTunnelAddr"
```

**이렇게 보이면 성공**:

```txt
NAME      CALICO-IP          TUNNEL
cp        192.168.56.10/24   10.244.x.x
worker1   192.168.56.11/24   10.244.x.x
worker2   192.168.56.12/24   10.244.x.x
```

- **`CALICO-IP` = 3.1의 `--node-ip`** (`kubernetes-internal-ip`가 노드 INTERNAL-IP를 가져옴). 3대가 모두 다르다.
- `TUNNEL` = 노드의 IP-in-IP 터널 인터페이스(`tunl0`)에 붙은 Pod 대역 주소.

> 이 줄은 `ssh cp` 한 줄로 부르느라 `\\\\.`로 썼다. cp 안에서 직접 칠 때는 `projectcalico\\.org`.

### 6.5 IP pool

```bash
ssh cp "kubectl get ippools.crd.projectcalico.org -o custom-columns=NAME:.metadata.name,CIDR:.spec.cidr,IPIP:.spec.ipipMode,VXLAN:.spec.vxlanMode,BLOCK:.spec.blockSize"
```

**이렇게 보이면 성공**:

```txt
NAME                  CIDR            IPIP     VXLAN   BLOCK
default-ipv4-ippool   10.244.0.0/16   Always   Never   26
```

**`10.244.0.0/16`** · IP-in-IP **`Always`** · VXLAN `Never` = 3장 manifest 값 그대로. 이 대역을 **`/26`(IP 64개) 블록**으로 나눠 노드에 준다.

### 6.6 노드의 경로

```bash
ssh cp 'ip route; ip link show eth0 | grep -o "mtu [0-9]*"'
```

**이렇게 보이면 성공** (블록 번호 · `cali...` 이름은 다름):

```txt
default via 192.168.56.1 dev eth0 proto dhcp src 192.168.56.10 metric 100
10.244.a.b/26 via 192.168.56.11 dev tunl0 proto 80 onlink mtu 8981
10.244.c.d/26 via 192.168.56.12 dev tunl0 proto 80 onlink mtu 8981
blackhole 10.244.e.f/26 proto 80
10.244.e.g dev cali0123456789a scope link metric 1024
10.244.e.h dev cali0123456789b scope link metric 1024
192.168.56.0/24 dev eth0 proto kernel scope link src 192.168.56.10 metric 100
mtu 9001
```

| 경로 | 뜻 |
| --- | --- |
| **`10.244.a.b/26 via 192.168.56.11 dev tunl0`** | worker1 블록으로 가는 패킷은 **터널(tunl0)로 감싸서 worker1 노드 주소로** |
| `10.244.c.d/26 via 192.168.56.12 dev tunl0` | worker2 블록도 같은 방식 |
| `blackhole 10.244.e.f/26` | cp 자기 블록. 할당 안 된 주소로 가는 패킷은 버린다 |
| `10.244.e.g dev cali...` | 이 노드의 Pod 하나마다 경로 하나 (`cali...` = Pod와 연결된 가상 인터페이스). cp에 CoreDNS 등이 없으면 이 줄이 없다 |
| `proto 80` | Calico가 넣은 경로라는 표시 |

- 2.4에서 본 **오버레이 방식이 노드 경로에 그대로** 나타난다. `dev tunl0` 경로가 **2줄**(다른 노드 2대)이어야 한다.
- 노드 블록(`/26`)은 2.3의 `spec.podCIDR`(`/24`)과 **다르다** → Calico는 자기 IP pool에서 준다.
- **MTU**: EC2 `eth0`은 **9001**(VPC 안 점보 프레임). Calico가 자동으로 맞추므로(`"mtu": 0`) 터널 경로는 **8981**(9001 − IP-in-IP 헤더 20)이 된다. 강의(로컬 VM 1500 → 1480)와 다른 점이고, 따로 설정할 것은 없다.

---

## 7. 서로 다른 노드의 Pod 통신 · 클러스터 DNS

worker1 · worker2에 Pod를 하나씩 띄워 Pod IP로 직접 통신해 본다.

### 7.1 Pod 실행

**WSL**:

```bash
ssh cp
```

**[rocky@cp ~]$**

```bash
kubectl run net-a --image=busybox:1.37 --overrides='{"spec":{"nodeName":"worker1"}}' -- sleep 3600
kubectl run net-b --image=busybox:1.37 --overrides='{"spec":{"nodeName":"worker2"}}' -- sleep 3600
kubectl wait --for=condition=Ready pod/net-a pod/net-b --timeout=90s
kubectl get pods -o wide
```

**이렇게 보이면 성공**:

```txt
pod/net-a created
pod/net-b created
pod/net-a condition met
pod/net-b condition met
NAME    READY   STATUS    RESTARTS   AGE   IP              NODE      NOMINATED NODE   READINESS GATES
net-a   1/1     Running   0          ..s   10.244.a.x      worker1   <none>           <none>
net-b   1/1     Running   0          ..s   10.244.c.y      worker2   <none>           <none>
```

`nodeName`을 직접 지정해 스케줄러를 거치지 않고 노드를 정했다. 두 Pod가 **각 노드의 블록**(6.6)에서 IP를 받았다.

### 7.2 다른 노드의 Pod로 ping

```bash
B=$(kubectl get pod net-b -o jsonpath='{.status.podIP}'); echo "net-b: $B"
kubectl exec net-a -- ping -c 3 $B
```

**이렇게 보이면 성공**:

```txt
net-b: 10.244.c.y
PING 10.244.c.y (10.244.c.y): 56 data bytes
64 bytes from 10.244.c.y: seq=0 ttl=62 time=..ms
64 bytes from 10.244.c.y: seq=1 ttl=62 time=..ms
64 bytes from 10.244.c.y: seq=2 ttl=62 time=..ms

--- 10.244.c.y ping statistics ---
3 packets transmitted, 3 packets received, 0% packet loss
```

**`0% packet loss`**. worker1에서 IP-in-IP로 감싸 worker2의 `192.168.56.12`로 보냈고, VPC는 노드 주소만 봤다. 받는 쪽이 본 출발지는 **net-a의 Pod IP 그대로**(NAT 없음).

> `ttl=62` = 64에서 노드 2개(worker1 · worker2)를 지나며 1씩 줄었다.

### 7.3 클러스터 DNS

```bash
kubectl exec net-a -- nslookup kubernetes.default.svc.cluster.local
```

**이렇게 보이면 성공**:

```txt
Server:		10.96.0.10
Address:	10.96.0.10:53

Name:	kubernetes.default.svc.cluster.local
Address: 10.96.0.1
```

net-a가 클러스터 DNS의 **Service 주소 `10.96.0.10`** 에 물어서 apiserver의 Service 주소 **`10.96.0.1`** 을 받았다. kube-proxy 규칙이 `10.96.0.10`을 CoreDNS Pod IP로 바꿔 전달하므로, CoreDNS가 어느 노드에 있든 같은 주소로 묻는다. 3.6에서 앱이 `dashboard-api` 같은 Service 이름으로 서로를 찾는 것이 이 경로다.

### 7.4 정리

```bash
kubectl delete pod net-a net-b --now
```

**이렇게 보이면 성공**: `pod "net-a" deleted` · `pod "net-b" deleted`.

> 3.1에서 `br_netfilter` 모듈은 올리지 않았다. Calico는 Pod를 리눅스 브리지가 아니라 가상 인터페이스(`cali...`)와 노드 경로로 연결하므로 이 모듈 없이 Pod 통신 · Service 주소가 동작한다.

`exit`로 WSL에 나온다.

---

## 8. 정지 · 기동 후 복귀 · 스냅샷 (선택)

**WSL**:

```bash
cd ~/iot-cloud/iot-app
bash infra/step3/ec2/stop-cluster.sh
bash infra/step3/ec2/snapshot-cluster.sh save ch04-done   # 선택: 3.5 이후 크게 망가지면 여기로
bash infra/step3/ec2/start-cluster.sh
sleep 120
ssh cp kubectl get nodes
ssh cp "kubectl get pods -n kube-system | grep -E 'calico|coredns'"
```

**이렇게 보이면 성공**:

```txt
NAME      STATUS   ROLES           AGE   VERSION
cp        Ready    control-plane   ..d   v1.36.5
worker1   Ready    <none>          ..h   v1.36.5
worker2   Ready    <none>          ..h   v1.36.5
calico-kube-controllers-xxxxxxxxxx-xxxxx   1/1     Running   1 (..s ago)   ..m
calico-node-xxxxx                          1/1     Running   1 (..s ago)   ..m
calico-node-xxxxx                          1/1     Running   1 (..s ago)   ..m
calico-node-xxxxx                          1/1     Running   1 (..s ago)   ..m
coredns-xxxxxxxxxx-xxxxx                   1/1     Running   1 (..s ago)   ..d
coredns-xxxxxxxxxx-xxxxx                   1/1     Running   1 (..s ago)   ..d
```

노드 3대 **`Ready`**, Calico · CoreDNS가 **같은 이름으로** `Running` (`RESTARTS`만 1 증가). 기동 직후에는 `calico-node`가 `0/1`일 수 있다. 노드 경로를 다시 맞춘 뒤 `1/1`이 된다 → 1분 뒤 다시.

> 스냅샷은 지울 때까지 요금이 나간다. `ch04-done`을 만들었으면 앞 단계 것은 지워도 된다: `bash infra/step3/ec2/snapshot-cluster.sh list` → `delete ch02-done` · `delete ch03-done`.

---

## 9. 문제 해결

#### P1. 노드가 계속 `NotReady`, `calico-node`가 `Init:...`에서 멈춤

```bash
ssh cp "kubectl describe pod -n kube-system -l k8s-app=calico-node | grep -A5 Events | tail -20"
```

- `ErrImagePull` · `ImagePullBackOff` → 노드에서 `quay.io`에 못 나간다. `ssh worker1 'curl -sI https://quay.io | head -1'` (`HTTP/2 200`이어야 함). 라우팅 테이블 · IGW(3.0) 확인.
- `Insufficient memory` 등 → 드묾. `kubectl describe node`의 `Allocated resources` 확인.

#### P2. `calico-node`가 `0/1 Running`에서 오래 머묾 (`Readiness probe failed: calico/node is not ready: BIRD is not ready: BGP not established with 192.168.56.x`)

노드끼리 BGP(TCP 179)가 안 붙는다. 보안 그룹의 **같은 그룹 전체 허용(`-1`)** 규칙이 있는지 확인한다 (3.0). `kubectl logs -n kube-system {calico-node 이름} -c calico-node | grep -i bgp | tail` 로 상대 주소가 `192.168.56.x`인지도 본다 (아니면 P5).

#### P3. `kubectl apply` → `The CustomResourceDefinition "..." is invalid: metadata.annotations: Too long`

CRD가 커서 `apply`가 남기는 주석 한도를 넘었다. 서버 쪽 적용으로 다시:

```bash
kubectl apply --server-side -f calico.yaml
```

#### P4. 노드는 `Ready`인데 7.2 ping이 `100% packet loss` (같은 노드끼리는 됨)

다른 노드로 가는 IP-in-IP 패킷이 막혔다.

- 보안 그룹이 "모든 TCP"만 허용하면 IP 프로토콜 4가 막힌다 → **프로토콜 `-1`** (3.0 결정).
- 6.6에 `dev tunl0` 경로가 2개 있는지. 없으면 P2.
- 6.5 IP pool이 `IPIP Always`인지.

#### P5. 6.4 `CALICO-IP`가 `192.168.56.x`가 아님 · 3대가 같은 값

`IP_AUTODETECTION_METHOD`가 안 들어갔다 (원본 manifest를 썼을 가능성). 3.1의 `grep` 확인 → 고쳐서 `kubectl apply -f calico.yaml` → `kubectl rollout restart ds/calico-node -n kube-system`.

#### P6. 6.5 IP pool이 `192.168.0.0/16`

`CALICO_IPV4POOL_CIDR`를 안 넣은 원본으로 처음 설치했다. **IP pool은 처음 만들 때만 정해진다** (나중에 manifest를 고쳐도 안 바뀜). Pod가 아직 앱 없이 시스템 Pod뿐이므로 지우고 다시 설치하는 게 가장 깔끔하다:

```bash
kubectl delete -f calico.yaml
kubectl delete ippools.crd.projectcalico.org --all 2>/dev/null
# 노드 3대에서: sudo rm -rf /etc/cni/net.d/*calico* ; sudo reboot
```

그 뒤 3.1의 `grep`으로 manifest를 확인하고 4장부터.

#### P7. CoreDNS가 `Running`인데 `0/1` (Ready 아님) · 7.3이 `connection timed out`

CoreDNS가 apiserver Service(`10.96.0.1`)에 못 닿는다. `kubectl logs -n kube-system -l k8s-app=kube-dns | tail` 에 `i/o timeout`이면 kube-proxy를 확인: `kubectl get pods -n kube-system -l k8s-app=kube-proxy` 3개 `Running`인지. P4도 함께 본다.

#### P8. 7.1 `net-a`가 `ContainerCreating`에서 멈춤 · `ErrImagePull` (`toomanyrequests`)

Docker Hub 익명 내려받기 횟수 제한. 잠시 뒤 다시 하거나, 다른 노드에 이미 받은 이미지가 있으면 `nodeName`을 그 노드로.

#### P9. `kubectl logs` / `exec` → `tls: internal error`

그 노드의 kubelet 서빙 인증서가 없다 (3.3 5장 승인 전이거나 1년 갱신 직후). 3.3 5.2 · 5.3으로 요청자 확인 후 승인.

---

## 10. 결과 요약

### 완료 기준

| 확인 | 기준 | 어디서 |
| --- | --- | --- |
| 원인 | `NetworkReady=false` · `no network config found in /etc/cni/net.d` | 1장 |
| Pod 대역 | `podSubnet` · `--cluster-cidr` · `clusterCIDR` 모두 `10.244.0.0/16` | 2.3 |
| manifest | v3.33.1, `IP_AUTODETECTION_METHOD=kubernetes-internal-ip` · `CALICO_IPV4POOL_CIDR=10.244.0.0/16` | 3장 |
| 노드 | 3대 **`Ready`**, `NetworkReady=true`, worker taint `<none>` | 5.3 · 6.2 · 6.3 |
| Pod | `calico-node` 3개 · `calico-kube-controllers` · CoreDNS 2개 `Running`, CoreDNS IP `10.244.x.x` | 5.3 |
| Calico 설정 | 노드 주소 `192.168.56.10 ~ .12`, IP pool `10.244.0.0/16` · `IPIP Always` · `/26` | 6.4 · 6.5 |
| 경로 | `dev tunl0` 경로 2개 (다른 노드 블록) | 6.6 |
| 통신 | worker1 Pod → worker2 Pod `0% packet loss`, `nslookup` → `10.96.0.1` | 7장 |
| 재기동 | 정지 · 기동 후 노드 `Ready`, Calico · CoreDNS 같은 이름 `Running` | 8장 |

### 클러스터 상태 (시작 → 끝)

| 항목 | 시작 (3.3 끝) | 끝 (3.4) |
| --- | --- | --- |
| 노드 | 3대 `NotReady` | 3대 **`Ready`** |
| 네트워크 플러그인 | 없음 | **Calico v3.33.1** (manifest), IP pool `10.244.0.0/16`, IP-in-IP, 노드 주소 `kubernetes-internal-ip` |
| CNI 설정 | `/etc/cni/net.d` 비어 있음 | `10-calico.conflist` · `calico-kubeconfig` |
| taint | 3대 `not-ready`, cp `control-plane` | cp `control-plane`만 |
| CoreDNS | `Pending` | `Running` (Pod 대역 IP) |
| 스냅샷 (선택) | `ch03-done` | `ch04-done` 추가 |

### 실제 실행 결과 (실행 후 채움)

| 항목 | 결과 |
| --- | --- |
| 실행 날짜 | |
| `apply` → 노드 3대 Ready까지 걸린 시간 | |
| CoreDNS가 놓인 노드 | |
| 노드별 블록 (6.6) | |
| 터널 경로 MTU | |
| 7.2 ping 시간 | |

다음 단계: **3.5 AWS 서비스 준비** (SQS · SNS · DynamoDB · IoT Core, IAM 사용자와 키).
