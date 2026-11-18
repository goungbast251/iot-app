#!/usr/bin/env bash
# step3.1 노드 사전 준비 (Rocky Linux 9, EC2): kubeadm 이 요구하는 노드 상태를 한 번에 만든다
#   강의 "Kubernetes Core" 02-01 prepare-node.sh 기반. 다른 곳은 [바꿈] · [추가] 로 표시했다
#
# 사용 (노드 안에서): sudo bash prepare-node.sh {이 노드의 클러스터 IP}
#   예: sudo bash prepare-node.sh 192.168.56.11
# 여러 번 실행해도 결과가 같다. 마지막에 재부팅한다
set -euo pipefail

NODE_IP="${1:?노드의 클러스터 IP를 인수로 지정한다 (예: 192.168.56.11)}"
K8S_MINOR="v1.36"
# [추가] 패치 버전까지 고정한다. 3.2의 kubeadm-config.yaml(kubernetesVersion v1.36.5)과 같아야 한다
K8S_VERSION="1.36.5"

[ "$(id -u)" -eq 0 ] || { echo "sudo 로 실행한다: sudo bash $0 $NODE_IP" >&2; exit 1; }
# [추가] 인수가 이 노드의 IP가 맞는지 확인한다 (worker1에 .12를 넣는 실수 방지)
ip -4 -o addr show | grep -q " ${NODE_IP}/" || { echo "이 노드에 ${NODE_IP} 주소가 없다. 인수를 확인한다" >&2; exit 1; }

echo "[1/10] 패키지 갱신"
dnf -y update

echo "[2/10] 노드 이름 등록"
grep -q "192.168.56.10 cp" /etc/hosts || cat <<EOF >> /etc/hosts
192.168.56.10 cp
192.168.56.11 worker1
192.168.56.12 worker2
EOF

echo "[3/10] 시간 동기화 확인"
systemctl enable --now chronyd

echo "[4/10] swap 비활성화 (EC2 Rocky AMI에는 swap이 없어 바뀌는 것이 없다)"
swapoff -a
sed -i '/\sswap\s/ s/^\([^#]\)/#\1/' /etc/fstab
systemctl daemon-reload
for unit in $(systemctl list-units --type swap --all --plain --no-legend | awk '{print $1}'); do
  case "$(systemctl show -p FragmentPath --value "$unit")" in
    /run/systemd/generator*) systemctl mask "$unit" ;;
  esac
done

echo "[5/10] SELinux permissive"
setenforce 0 || true
sed -i 's/^SELINUX=enforcing/SELINUX=permissive/' /etc/selinux/config

echo "[6/10] firewalld 비활성화 (EC2 Rocky AMI에는 없어 건너뛴다)"
if systemctl cat firewalld > /dev/null 2>&1; then
  systemctl disable --now firewalld
fi

echo "[7/10] 커널 파라미터"
cat <<EOF > /etc/sysctl.d/k8s.conf
net.ipv4.ip_forward = 1
EOF
sysctl --system > /dev/null

echo "[8/10] containerd"
# [추가] dnf config-manager 명령이 들어 있는 패키지 (이미 있으면 그대로)
dnf -y install dnf-plugins-core
dnf config-manager --add-repo https://download.docker.com/linux/rhel/docker-ce.repo
dnf -y install containerd.io
containerd config default > /etc/containerd/config.toml
sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml
systemctl enable --now containerd
# [추가] 설정이 바뀌었으면 다시 읽는다 (두 번째 실행 때)
systemctl restart containerd

echo "[9/10] Kubernetes 패키지 (${K8S_VERSION})"
cat <<EOF > /etc/yum.repos.d/kubernetes.repo
[kubernetes]
name=Kubernetes
baseurl=https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/rpm/
enabled=1
gpgcheck=1
gpgkey=https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/rpm/repodata/repomd.xml.key
exclude=kubelet kubeadm kubectl cri-tools kubernetes-cni
EOF
# [바꿈] 강의는 저장소의 최신 1.36.x, 여기서는 ${K8S_VERSION} 고정
dnf -y install "kubelet-${K8S_VERSION}" "kubeadm-${K8S_VERSION}" "kubectl-${K8S_VERSION}" cri-tools \
  --disableexcludes=kubernetes
cat <<EOF > /etc/crictl.yaml
runtime-endpoint: unix:///run/containerd/containerd.sock
EOF

echo "[10/10] kubelet 노드 IP와 기동"
echo "KUBELET_EXTRA_ARGS=--node-ip=${NODE_IP}" > /etc/sysconfig/kubelet
systemctl enable --now kubelet

echo "완료. 재부팅한다 (접속이 끊긴다. 1분 뒤 다시 접속)"
systemctl reboot
