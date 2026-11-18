# step3.1 따라 하기: 노드 준비 (kubeadm 설치 전)

step3.0에서 만든 빈 서버 3대(cp · worker1 · worker2)를 **kubeadm이 요구하는 상태**로 만든다. kubeadm은 Kubernetes 부품을 직접 설치하지 않는다. "kubelet과 컨테이너 런타임이 이미 돌고 있다"고 보고 그 위에 Control Plane을 띄운다. 그래서 그 바닥을 미리 깔아 두는 단계다. 클러스터 설치가 실패하는 원인은 대부분 여기에 있다.

| 노드 | 하는 방법 | 이유 |
| --- | --- | --- |
| `cp` | **한 단계씩 직접** (2 ~ 10장) | 무엇을 왜 바꾸는지 하나씩 확인하며 배운다 |
| `worker1` · `worker2` | 같은 단계를 묶은 **스크립트 한 번** (11장) | cp에서 확인한 것을 그대로 반복 |

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다.
- 상자 위에 **어디서 실행하는지**(`WSL` 또는 `[rocky@cp ~]$`)를 적었다. 프롬프트를 꼭 확인한다.
- 상자마다 **"이렇게 보이면 성공"** 출력이 있다. 다르면 14. 문제 해결에서 같은 증상을 찾는다.

> **이 문서의 출력은 아직 실제 결과가 아니다.** 노드 안의 출력은 참고 강의 "Kubernetes Core" 02-01의 출력 예(arm64 Mac 기준)를 EC2(x86_64)에 맞게 옮긴 것이다. 실제로 실행한 뒤 화면 그림과 함께 바꿔 넣는다.<br />
> 버전 숫자(containerd 2.x, 커널 번호)와 시간은 내 화면과 다를 수 있다. **굵은 글자**가 같으면 성공이다.<br />
> 노드마다 10분 안팎 걸린다 (대부분 패키지 내려받기).

---

## 목차

- 0. 시작 전에
- 1. 왜 하나 (준비 항목 10개)
- 2. 패키지 갱신 (cp)
- 3. 노드 이름 등록 (cp)
- 4. 시간 동기화 확인 (cp)
- 5. swap · firewalld 확인 (cp)
- 6. SELinux permissive (cp)
- 7. 커널 파라미터 (cp)
- 8. containerd 설치와 설정 (cp)
- 9. Kubernetes 패키지 설치 (cp)
- 10. kubelet 노드 IP와 기동 (cp)
- 11. worker 노드 준비 (스크립트)
- 12. 3대 한꺼번에 확인
- 13. 디스크 스냅샷 (선택) · 정지
- 14. 문제 해결
- 15. 결과 요약

---

## 0. 시작 전에

### 0.1 필요한 것

| 항목 | 확인 (WSL) | 이렇게 나오면 됨 |
| --- | --- | --- |
| step3.0 완료 | `ssh cp hostname; ssh worker1 hostname; ssh worker2 hostname` | `cp` · `worker1` · `worker2` |
| 최신 코드 | `cd ~/iot-cloud/iot-app && git pull && ls infra/step3/node/` | `prepare-node.sh` |

노드가 꺼져 있으면(`Connection timed out`) 먼저 켠다:

```bash
cd ~/iot-cloud/iot-app
bash infra/step3/ec2/start-cluster.sh
```

### 0.2 버전

| 부품 | 버전 | 정한 곳 |
| --- | --- | --- |
| Rocky Linux | 9.x 최신 (2장에서 갱신) | AMI + `dnf update` |
| containerd | Docker 저장소의 최신 2.x | 8장 |
| kubelet · kubeadm · kubectl | **1.36.5 고정** | 9장 (3.2의 `kubeadm-config.yaml`과 같아야 함) |
| cri-tools (crictl) | 1.36.x | 9장 |

---

## 1. 왜 하나 (준비 항목 10개)

| 항목 | 하는 것 | 안 하면 | 이 단계 |
| --- | --- | --- | --- |
| 패키지 갱신 | OS 패키지 · 커널을 최신으로 | 보안 패치가 빠지고, 뒤에 설치하는 패키지와 의존성이 안 맞을 수 있다 | 2장 |
| 노드 이름 등록 | 3대의 이름 · 클러스터 IP를 `/etc/hosts`에 | 이름으로 다른 노드를 못 찾는다 | 3장 |
| 시간 동기화 | 노드 시간을 외부 시간 서버와 맞춤 | 인증서 유효 기간 검사가 어긋나 부품 사이 TLS 연결이 실패할 수 있다 | 4장 |
| swap 끄기 | 메모리 스왑 끔 | kubelet이 기본 설정에서 안 뜬다. 메모리 기준 배치 · 축출이 부정확 | 5장 (EC2는 원래 없음) |
| 방화벽 끄기 | firewalld 끔 | 부품 · 애드온이 쓰는 포트가 막힌다 | 5장 (EC2는 원래 없음) |
| SELinux | permissive | 컨테이너가 노드 파일에 접근할 때 거부될 수 있다 | 6장 |
| 패킷 전달 | `net.ipv4.ip_forward = 1` | 노드를 거쳐 Pod로 가는 패킷이 전달되지 않는다 | 7장 |
| 컨테이너 런타임 | containerd + CRI 켜기 + systemd cgroup | kubelet이 컨테이너를 못 띄우거나, 자원이 빠듯할 때 노드가 불안정 | 8장 |
| 패키지 저장소 | Kubernetes 저장소 등록 + 버전 고정 | OS 갱신 때 Kubernetes 버전이 멋대로 바뀐다 | 9장 |
| kubelet 노드 IP | `--node-ip` 지정 | 노드 주소가 잘못 잡힐 수 있다 (EC2는 eth0 하나라 같은 값이지만 명시) | 10장 |

> 방화벽을 끄는 대신 AWS **보안 그룹**이 바깥을 막는다 (step3.0: 노드끼리는 모두 허용, 밖에서는 내 IP의 22 · NodePort만). 운영 환경이라면 노드 방화벽도 켜고 필요한 포트만 연다.

강의(로컬 VM)와 다른 점:

| | 강의 (VirtualBox VM) | step3.1 (EC2) |
| --- | --- | --- |
| swap · firewalld | 있음 → 끈다 | **없음** → 확인만 |
| 노드 IP | NAT(10.0.2.15) · host-only 2개라 `--node-ip`가 꼭 필요 | eth0 하나라 같은 값이지만 명시 |
| Kubernetes 버전 | 저장소의 최신 1.36.x | **1.36.5 고정** |
| worker 스크립트 받기 | GitHub에서 `curl` | WSL에서 **`scp`로 복사** (레포가 비공개) |
| 스냅샷 | `vagrant snapshot save clean` | EBS 스냅샷 (선택, 13장) |

---

## 2. 패키지 갱신 (cp)

**WSL**에서 cp에 접속한다:

```bash
ssh cp
```

프롬프트가 `[rocky@cp ~]$`로 바뀐다. 이제부터 10장까지는 **cp 안에서** 실행한다.

**[rocky@cp ~]$**

```bash
sudo dnf -y update
```

3 ~ 5분 걸린다. **이렇게 보이면 성공** (중간 생략):

```txt
Rocky Linux 9 - BaseOS                          ...
Rocky Linux 9 - AppStream                       ...
Dependencies resolved.
...
Installing:
 kernel                           x86_64  5.14.0-...         baseos     ...
Upgrading:
...
Complete!
```

마지막 줄 **`Complete!`**. 새 커널이 설치되었으므로 재부팅한다 (접속이 끊긴다):

```bash
sudo systemctl reboot
```

1분쯤 뒤 **WSL**에서 다시 접속해 버전을 본다:

```bash
ssh cp
```

**[rocky@cp ~]$**

```bash
cat /etc/rocky-release
uname -r
```

**이렇게 보이면 성공**:

```txt
Rocky Linux release 9.x (Blue Onyx)
5.14.0-xxx.el9_x.x86_64
```

---

## 3. 노드 이름 등록 (cp)

**[rocky@cp ~]$**

```bash
cat <<EOF | sudo tee -a /etc/hosts
192.168.56.10 cp
192.168.56.11 worker1
192.168.56.12 worker2
EOF
getent ahostsv4 worker1 worker2
```

**이렇게 보이면 성공**:

```txt
192.168.56.10 cp
192.168.56.11 worker1
192.168.56.12 worker2
192.168.56.11   STREAM worker1
192.168.56.11   DGRAM
192.168.56.11   RAW
192.168.56.12   STREAM worker2
192.168.56.12   DGRAM
192.168.56.12   RAW
```

step3.0에서 해석되지 않던 `worker1` · `worker2`가 **클러스터 IP(사설 IP)로** 해석된다. 같은 주소가 세 줄씩인 것은 소켓 종류(STREAM · DGRAM · RAW)마다 한 번씩 보여 주기 때문이다.

> 이 명령은 **한 번만** 실행한다. 두 번 하면 같은 줄이 두 번 들어간다 (해는 없지만 지저분함). 확인: `grep -c 'worker1' /etc/hosts` → `1`.

---

## 4. 시간 동기화 확인 (cp)

Rocky Linux는 시간 동기화 서비스 `chronyd`를 기본으로 켠다. EC2에서는 AWS 시간 서버(169.254.169.123)와 맞춘다.

**[rocky@cp ~]$**

```bash
systemctl is-active chronyd
timedatectl | grep -E "synchronized|NTP service"
```

**이렇게 보이면 성공**:

```txt
active
System clock synchronized: yes
              NTP service: active
```

**`synchronized: yes`** 이면 된다. 방금 재부팅해서 `no`면 1분 뒤 다시 본다.

---

## 5. swap · firewalld 확인 (cp)

강의는 여기서 swap과 firewalld를 끈다. EC2 Rocky AMI에는 **둘 다 없으므로 확인만** 한다.

**[rocky@cp ~]$**

```bash
swapon --show | wc -l
grep -c swap /etc/fstab
systemctl list-units --type swap --all --no-legend | wc -l
systemctl is-active firewalld
```

**이렇게 보이면 성공**:

```txt
0
0
0
inactive
```

- 위 3줄 `0` = 켜진 swap 없음, fstab에 swap 줄 없음, systemd가 자동으로 만든 swap 유닛 없음
- `inactive` = firewalld가 돌지 않는다 (설치되어 있지 않아도 `inactive`)

> 0이 아닌 숫자가 나오면 이 AMI에 swap이 있는 것이다 → P3.

---

## 6. SELinux permissive (cp)

**[rocky@cp ~]$**

```bash
getenforce
sudo setenforce 0
sudo sed -i 's/^SELINUX=enforcing/SELINUX=permissive/' /etc/selinux/config
getenforce
grep "^SELINUX=" /etc/selinux/config
```

**이렇게 보이면 성공**:

```txt
Enforcing
Permissive
SELINUX=permissive
```

| 명령 | 뜻 |
| --- | --- |
| `setenforce 0` | **지금 이 순간**만 permissive로 바꾼다 (재부팅하면 원래대로) |
| `sed ... /etc/selinux/config` | 설정 파일을 바꿔 **재부팅 후에도** permissive |

permissive는 정책 위반을 **기록만 하고 막지 않는** 모드다. 완전히 끄는 것(disabled)과 달리 기록은 남는다.

> 첫 줄이 이미 `Permissive`면 AMI가 처음부터 permissive인 것이다. 나머지 줄은 그대로 실행해도 된다.

---

## 7. 커널 파라미터 (cp)

**[rocky@cp ~]$**

```bash
cat <<EOF | sudo tee /etc/sysctl.d/k8s.conf
net.ipv4.ip_forward = 1
EOF
sudo sysctl --system | grep -A1 k8s.conf
sysctl net.ipv4.ip_forward
```

**이렇게 보이면 성공**:

```txt
net.ipv4.ip_forward = 1
* Applying /etc/sysctl.d/k8s.conf ...
net.ipv4.ip_forward = 1
net.ipv4.ip_forward = 1
```

마지막 줄 **`net.ipv4.ip_forward = 1`**. 노드가 받은 패킷을 다른 곳(Pod)으로 넘겨줄 수 있게 된다. `/etc/sysctl.d/`의 파일은 부팅할 때마다 다시 적용되므로 재부팅해도 유지된다. Kubernetes가 꼭 요구하는 커널 설정은 이것 하나다 (Calico가 더 필요로 하는 것은 3.4에서 확인).

---

## 8. containerd 설치와 설정 (cp)

kubelet은 **CRI**(Container Runtime Interface)라는 약속된 방식으로 컨테이너 런타임에게 "이 컨테이너 띄워 줘"라고 요청한다. 그 런타임으로 containerd를 쓴다. step2의 Docker도 안에서는 containerd를 쓴다.

### 8.1 설치

**[rocky@cp ~]$**

```bash
sudo dnf -y install dnf-plugins-core
sudo dnf config-manager --add-repo https://download.docker.com/linux/rhel/docker-ce.repo
sudo dnf -y install containerd.io
containerd --version
```

**이렇게 보이면 성공** (마지막 줄):

```txt
containerd containerd.io 2.x.x ...
```

> `dnf-plugins-core`는 `dnf config-manager` 명령이 들어 있는 패키지다. 이미 있으면 `Nothing to do`가 나온다 (강의에는 없는 줄, EC2 AMI에 없을 경우 대비).

### 8.2 CRI 켜기: 기본 설정 새로 만들기

패키지에 들어 있는 설정 파일을 본다:

```bash
grep -v "^#" /etc/containerd/config.toml | grep -v "^$"
```

```txt
disabled_plugins = ["cri"]
```

이 패키지는 Docker Engine용이라 **CRI를 꺼 두었다**. 이대로면 kubelet이 containerd에 요청할 수 없다. containerd의 기본 설정을 새로 만들어 덮어쓴다:

```bash
containerd config default | sudo tee /etc/containerd/config.toml > /dev/null
grep -n "SystemdCgroup" /etc/containerd/config.toml
```

**이렇게 보이면 성공** (줄 번호는 다를 수 있음):

```txt
89:            SystemdCgroup = false
```

### 8.3 systemd cgroup 드라이버

cgroup은 프로세스의 CPU · 메모리 사용을 제한하는 커널 기능이다 (step3.10의 requests · limits가 결국 이것). Rocky Linux 9는 **systemd**가 cgroup을 관리하므로 containerd도 같은 방식(`SystemdCgroup = true`)을 써야 한다. 관리자가 둘이면 자원이 빠듯할 때 노드가 불안정해진다.

```bash
sudo sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml
grep -n "SystemdCgroup" /etc/containerd/config.toml
sudo systemctl enable --now containerd
systemctl is-active containerd
```

**이렇게 보이면 성공**:

```txt
89:            SystemdCgroup = true
Created symlink /etc/systemd/system/multi-user.target.wants/containerd.service → /usr/lib/systemd/system/containerd.service.
active
```

**`SystemdCgroup = true`** 와 **`active`**. kubelet은 이 값을 containerd에서 읽어 같은 드라이버를 쓰므로, cgroup 드라이버는 **containerd 한 곳에서만** 정한다.

---

## 9. Kubernetes 패키지 설치 (cp)

### 9.1 저장소 등록

**[rocky@cp ~]$**

```bash
cat <<EOF | sudo tee /etc/yum.repos.d/kubernetes.repo
[kubernetes]
name=Kubernetes
baseurl=https://pkgs.k8s.io/core:/stable:/v1.36/rpm/
enabled=1
gpgcheck=1
gpgkey=https://pkgs.k8s.io/core:/stable:/v1.36/rpm/repodata/repomd.xml.key
exclude=kubelet kubeadm kubectl cri-tools kubernetes-cni
EOF
```

| 줄 | 뜻 |
| --- | --- |
| `baseurl=.../v1.36/rpm/` | 저장소 주소가 마이너 버전마다 따로 있다. 이 저장소에서는 1.36.x만 나온다 |
| `gpgcheck=1` · `gpgkey=...` | 받은 패키지가 진짜 Kubernetes 것인지 서명으로 확인 |
| `exclude=...` | `dnf update`(OS 갱신) 때 이 패키지들은 **건드리지 않는다**. 클러스터 버전은 업그레이드 절차로만 올린다 |

### 9.2 설치 (1.36.5 고정)

```bash
sudo dnf -y install kubelet-1.36.5 kubeadm-1.36.5 kubectl-1.36.5 cri-tools --disableexcludes=kubernetes
```

`exclude=`로 막아 두었으므로 설치할 때만 `--disableexcludes=kubernetes`로 잠깐 푼다. 1 ~ 2분.

**이렇게 보이면 성공** (중간 생략):

```txt
Installing:
 cri-tools           x86_64      1.36.x-150500.1.1       kubernetes   ...
 kubeadm             x86_64      1.36.5-150500.1.1       kubernetes   ...
 kubectl             x86_64      1.36.5-150500.1.1       kubernetes   ...
 kubelet             x86_64      1.36.5-150500.1.1       kubernetes   ...
Installing dependencies:
 kubernetes-cni      x86_64      1.x.x-150500.1.1        kubernetes   ...
...
Complete!
```

처음 이 저장소를 쓰면 서명 키를 받아들일지 묻는 줄(`Importing GPG key ...`)이 나오고 `-y`라 자동으로 받아들인다.

```bash
kubeadm version -o short
kubelet --version
kubectl version --client
```

**이렇게 보이면 성공**:

```txt
v1.36.5
Kubernetes v1.36.5
Client Version: v1.36.5
Kustomize Version: v5.x.x
```

> `kubectl`에 Kustomize가 들어 있다 (`kubectl apply -k`). 3.13에서 따로 설치하는 `kustomize`는 helm 차트를 다루기 위한 것이다.

### 9.3 crictl 설정

crictl은 kubelet과 같은 CRI로 containerd에 붙는 **점검 도구**다 (`docker ps`와 비슷). 어느 소켓에 붙을지 정해 둔다:

```bash
cat <<EOF | sudo tee /etc/crictl.yaml
runtime-endpoint: unix:///run/containerd/containerd.sock
EOF
sudo crictl version
```

**이렇게 보이면 성공**:

```txt
runtime-endpoint: unix:///run/containerd/containerd.sock
Version:  0.1.0
RuntimeName:  containerd
RuntimeVersion:  v2.x.x
RuntimeApiVersion:  v1
```

**`RuntimeName: containerd`** 와 **`RuntimeApiVersion: v1`** = CRI가 켜져 있고 kubelet이 containerd에 요청할 수 있다. **step3.1의 핵심 완료 기준**이다.

---

## 10. kubelet 노드 IP와 기동 (cp)

**[rocky@cp ~]$**

```bash
echo "KUBELET_EXTRA_ARGS=--node-ip=192.168.56.10" | sudo tee /etc/sysconfig/kubelet
sudo systemctl enable --now kubelet
sleep 5
systemctl status kubelet --no-pager | head -5
```

**이렇게 보이면 성공**:

```txt
KUBELET_EXTRA_ARGS=--node-ip=192.168.56.10
Created symlink /etc/systemd/system/multi-user.target.wants/kubelet.service → /usr/lib/systemd/system/kubelet.service.
● kubelet.service - kubelet: The Kubernetes Node Agent
     Loaded: loaded (/usr/lib/systemd/system/kubelet.service; enabled; preset: disabled)
    Drop-In: /usr/lib/systemd/system/kubelet.service.d
             └─10-kubeadm.conf
     Active: activating (auto-restart) (Result: exit-code) since ...
```

**`activating (auto-restart)`** 가 **정상**이다. 이유를 본다:

```bash
sudo journalctl -u kubelet --no-pager -n 20 | grep -o 'failed to load kubelet config file[^,]*' | tail -1
```

```txt
failed to load kubelet config file
```

kubelet의 설정 파일 `/var/lib/kubelet/config.yaml`이 아직 없어서 몇 초마다 재시작한다. 이 파일은 **3.2의 `kubeadm init`(cp)과 3.3의 `kubeadm join`(worker)이 만든다**. 지금은 이 상태로 둔다.

cp 준비 끝. `exit`로 WSL로 나온다.

---

## 11. worker 노드 준비 (스크립트)

2 ~ 10장을 한 번에 하는 `infra/step3/node/prepare-node.sh`를 worker 2대에 쓴다. 강의는 GitHub에서 `curl`로 받지만, 이 레포는 비공개라 **WSL에서 `scp`로 복사**한다.

### 11.1 스크립트에서 강의와 다른 줄

| 줄 | 강의 | step3.1 |
| --- | --- | --- |
| 설치 버전 | `kubelet kubeadm kubectl` (최신 1.36.x) | `kubelet-1.36.5 ...` (고정) |
| 실행 전 확인 | 없음 | root인지, 인수 IP가 이 노드 것인지 (worker1에 `.12`를 넣는 실수 방지) |
| `dnf-plugins-core` | 없음 | 설치 (8.1과 같음) |
| containerd | `enable --now` | `enable --now` 후 `restart` (두 번 실행해도 새 설정을 읽게) |

### 11.2 복사하고 실행

**WSL**:

```bash
cd ~/iot-cloud/iot-app
scp infra/step3/node/prepare-node.sh worker1:
scp infra/step3/node/prepare-node.sh worker2:
ssh worker1 'sudo bash prepare-node.sh 192.168.56.11'
```

10분 안팎. **이렇게 보이면 성공** (단계 사이 출력은 생략):

```txt
[1/10] 패키지 갱신
...
[10/10] kubelet 노드 IP와 기동
완료. 재부팅한다 (접속이 끊긴다. 1분 뒤 다시 접속)
Connection to ... closed by remote host.
```

마지막의 **`closed by remote host`** 는 재부팅 때문이다 (정상). worker2도 같은 방법으로 (**IP가 `.12`**):

```bash
ssh worker2 'sudo bash prepare-node.sh 192.168.56.12'
```

> 기다리기 싫으면 WSL 터미널을 하나 더 열어 worker1 · worker2를 **동시에** 돌려도 된다. 노드끼리 서로 기다리지 않는다.<br />
> 중간에 끊겨도(인터넷 · 노트북 절전) 같은 명령을 다시 실행하면 된다. 스크립트는 여러 번 실행해도 결과가 같다.

### 11.3 worker1 확인

1분 뒤 **WSL**:

```bash
ssh worker1 'cat /etc/rocky-release; getenforce; systemctl is-active containerd kubelet; cat /etc/sysconfig/kubelet; sudo crictl version | tail -2; getent hosts cp'
```

**이렇게 보이면 성공**:

```txt
Rocky Linux release 9.x (Blue Onyx)
Permissive
active
activating
KUBELET_EXTRA_ARGS=--node-ip=192.168.56.11
RuntimeVersion:  v2.x.x
RuntimeApiVersion:  v1
192.168.56.10   cp
```

kubelet은 cp와 같이 **`activating`**(설정 파일을 기다리며 재시작 반복)이 정상이다. worker2도 같은 명령에서 `worker1` → `worker2`로 바꿔 확인한다 (`--node-ip=192.168.56.12`).

---

## 12. 3대 한꺼번에 확인

**WSL**:

```bash
for n in cp worker1 worker2; do
  ssh $n 'printf "%-8s %-11s %-10s swap=%s fwd=%s containerd=%-7s kubelet=%-11s %s %s %s\n" \
    "$(hostname)" "$(getenforce)" "$(grep -o "node-ip=[0-9.]*" /etc/sysconfig/kubelet)" \
    "$(swapon --show | wc -l)" "$(sysctl -n net.ipv4.ip_forward)" \
    "$(systemctl is-active containerd)" "$(systemctl is-active kubelet)" \
    "$(kubeadm version -o short)" "$(sudo crictl version | grep -o "RuntimeApiVersion:.*")" \
    "$(grep -o "SystemdCgroup = true" /etc/containerd/config.toml)"'
done
```

**이렇게 보이면 성공** (한 줄씩):

```txt
cp       Permissive  node-ip=192.168.56.10 swap=0 fwd=1 containerd=active  kubelet=activating  v1.36.5 RuntimeApiVersion:  v1 SystemdCgroup = true
worker1  Permissive  node-ip=192.168.56.11 swap=0 fwd=1 containerd=active  kubelet=activating  v1.36.5 RuntimeApiVersion:  v1 SystemdCgroup = true
worker2  Permissive  node-ip=192.168.56.12 swap=0 fwd=1 containerd=active  kubelet=activating  v1.36.5 RuntimeApiVersion:  v1 SystemdCgroup = true
```

3줄이 **노드 이름 · node-ip만 다르고 나머지는 같으면** 성공이다.

> cp는 2장 이후 재부팅하지 않았다. 재부팅해도 유지되는지 보려면 `ssh cp 'sudo systemctl reboot'` → 1분 뒤 이 명령을 다시 실행한다 (worker는 스크립트가 이미 재부팅함).

---

## 13. 디스크 스냅샷 (선택) · 정지

### 13.1 스냅샷 (선택)

강의는 여기서 `vagrant snapshot save clean`으로 "kubeadm 전" 상태를 저장한다. EC2에서는 **EBS 스냅샷**이 대신이다. 3.2에서 크게 망가졌을 때 노드 준비(10분 × 3)를 다시 하지 않으려면 만든다. **안 만들어도 진행에는 지장 없다** (3.2의 `kubeadm reset`으로도 처음 상태로 돌아갈 수 있음).

**WSL** (노드를 먼저 정지해야 디스크 내용이 정확하다):

```bash
bash infra/step3/ec2/stop-cluster.sh
bash infra/step3/ec2/snapshot-cluster.sh save clean
bash infra/step3/ec2/snapshot-cluster.sh list
```

**이렇게 보이면 성공** (5 ~ 10분):

```txt
stopped: worker1 · worker2
stopped: cp
snapshot: cp clean → snap-xxxxxxxxxxxxxxxxx
snapshot: worker1 clean → snap-xxxxxxxxxxxxxxxxx
snapshot: worker2 clean → snap-xxxxxxxxxxxxxxxxx
완료: 3개 completed
...
|  cp     |  clean |  snap-xxxxxxxxxxxxxxxxx  |  completed |  2026-11-..  |
|  worker1|  clean |  snap-xxxxxxxxxxxxxxxxx  |  completed |  2026-11-..  |
|  worker2|  clean |  snap-xxxxxxxxxxxxxxxxx  |  completed |  2026-11-..  |
```

| 알아 둘 것 | |
| --- | --- |
| 요금 | 스냅샷은 **지울 때까지** 요금이 나간다 (바뀐 블록만 저장하므로 디스크보다 싸다) |
| 지우기 | `bash infra/step3/ec2/snapshot-cluster.sh delete clean`. `delete-cluster.sh`도 iot-step3 스냅샷을 함께 지운다 |
| 되돌리기 | 스크립트에는 넣지 않았다. 필요하면 EC2 콘솔 → 인스턴스 → **루트 볼륨 교체** → 스냅샷 선택 |

### 13.2 오늘 끝낼 때

```bash
bash infra/step3/ec2/stop-cluster.sh
```

(13.1에서 이미 정지했으면 아무것도 출력되지 않는다.) 다음에 시작할 때는 `start-cluster.sh` → 3.2.

---

## 14. 문제 해결

#### P1. `dnf -y update` 중 `Curl error (28): Timeout` / `Cannot download repomd.xml`

노드가 인터넷에 못 나간다 (서브넷의 라우팅 · 인터넷 게이트웨이 문제) 또는 저장소 서버가 잠깐 느리다. 노드에서 `curl -sI https://dl.rockylinux.org | head -1`이 `HTTP/...`를 돌려주는지 본다. 돌려주면 같은 명령을 다시 실행한다. 아무것도 안 나오면 step3.0을 `delete-cluster.sh` → `create-cluster.sh`로 다시 만든다.

#### P2. `sudo: dnf config-manager: command not found` / `No such command: config-manager`

`dnf-plugins-core`가 없다. `sudo dnf -y install dnf-plugins-core` 후 다시.

#### P3. 5장에서 swap 숫자가 0이 아님

AMI에 swap이 있다. 강의 방식대로 끈다:

```bash
sudo swapoff -a
sudo sed -i '/\sswap\s/ s/^\([^#]\)/#\1/' /etc/fstab
sudo systemctl daemon-reload
systemctl list-units --type swap --all --no-legend
```

마지막 줄에 나온 유닛 이름(예: `dev-xvdb.swap`)을 `sudo systemctl mask {유닛 이름}`. worker는 스크립트가 같은 일을 한다.

#### P4. 9.2에서 `No match for argument: kubelet-1.36.5`

저장소 파일(`/etc/yum.repos.d/kubernetes.repo`)이 없거나 오타다. `cat /etc/yum.repos.d/kubernetes.repo`로 9.1과 같은지 보고, 다르면 9.1을 다시 실행한다. `--disableexcludes=kubernetes`를 빠뜨려도 같은 오류가 난다.

#### P5. 9.2에서 `GPG check FAILED` / `public key ... is not installed`

서명 키를 못 받았다 (일시적인 네트워크 문제가 많다). `sudo dnf clean all` 후 9.2를 다시.

#### P6. `crictl version`이 `connect: connection refused` / `validate service connection: ... unknown service runtime.v1.RuntimeService`

| 증상 | 원인 | 해결 |
| --- | --- | --- |
| `connection refused` / `no such file` | containerd가 안 돎 | `sudo systemctl restart containerd; systemctl is-active containerd` |
| `unknown service runtime.v1.RuntimeService` | **CRI가 꺼진 설정 그대로** (8.2를 건너뜀) | 8.2 → 8.3을 다시 하고 `sudo systemctl restart containerd` |

#### P7. `crictl` 실행마다 `WARN[0000] runtime connect using default endpoints ...`

`/etc/crictl.yaml`이 없다 → 9.3.

#### P8. kubelet이 `activating`이 아니라 `inactive` / `failed`

`sudo systemctl enable --now kubelet`을 빠뜨렸다. 10장을 다시. `activating (auto-restart)`가 **정상**이고, `failed`로 멈춰 있으면 `sudo journalctl -u kubelet -n 20 --no-pager`로 이유를 본다 (`config.yaml` 없음이면 정상, 다른 이유면 그 줄로 검색).

#### P9. 11.2에서 `이 노드에 192.168.56.12 주소가 없다`

worker1에 worker2의 IP를 넣었다. `ssh worker1 'sudo bash prepare-node.sh 192.168.56.11'`.

#### P10. 11.2가 중간에 끊김 (`Connection reset` / 노트북 절전)

같은 명령을 다시 실행한다. 이미 한 단계는 결과가 같게 다시 된다. 오래 걸리는 작업을 끊기지 않게 하려면 노드 안에서 `tmux`로 실행한다 (`sudo dnf -y install tmux` → `tmux` → 그 안에서 실행).

#### P11. 3장을 두 번 실행해 `/etc/hosts`에 같은 줄이 두 번

```bash
sudo sed -i '/^192\.168\.56\.1[0-2] /d' /etc/hosts
cat <<EOF | sudo tee -a /etc/hosts
192.168.56.10 cp
192.168.56.11 worker1
192.168.56.12 worker2
EOF
```

---

## 15. 결과 요약

### 완료 기준

| 확인 | 기준 | 어디서 |
| --- | --- | --- |
| 노드 이름 | 3대 모두 `cp` · `worker1` · `worker2`를 사설 IP로 해석 | 3장 · 11.3 |
| swap · SELinux · 방화벽 | swap 0, `Permissive`, firewalld 없음 | 12장 |
| 패킷 전달 | `net.ipv4.ip_forward = 1` | 12장 |
| containerd | `active`, `SystemdCgroup = true` | 12장 |
| **CRI** | **`crictl version` → `RuntimeApiVersion: v1`** (3대) | 12장 |
| Kubernetes 패키지 | kubeadm · kubelet · kubectl **v1.36.5** | 12장 |
| kubelet | 노드별 `--node-ip`, `activating`(설정 파일 대기) | 12장 |

### 노드 상태 (시작 → 끝)

| 항목 | 시작 (3.0 끝) | 끝 (3.1) |
| --- | --- | --- |
| OS | Rocky Linux 9 (AMI 시점) | Rocky Linux 9 최신 패키지 · 새 커널 |
| 노드 이름 해석 | 자기 이름만 | 3대 모두 |
| SELinux | Enforcing | Permissive |
| 커널 파라미터 | — | `net.ipv4.ip_forward = 1` |
| 컨테이너 런타임 | 없음 | containerd 2.x, CRI 켜짐, SystemdCgroup |
| Kubernetes | 없음 | kubelet · kubeadm · kubectl 1.36.5, 저장소 `exclude=`로 고정 |
| kubelet | 없음 | 노드 IP 지정, 설정 파일이 없어 재시작 반복 (정상) |
| 스냅샷 (선택) | — | `clean` |

### 실제 실행 결과 (실행 후 채움)

| 항목 | 결과 |
| --- | --- |
| 실행 날짜 | |
| Rocky Linux · 커널 | |
| containerd 버전 | |
| 노드당 걸린 시간 (cp 수동 / worker 스크립트) | |
| 12장 출력 | |

다음 단계: **3.2 Control Plane 구성** (`kubeadm-config.yaml` → `kubeadm init`, kubeconfig, static Pod 확인).
