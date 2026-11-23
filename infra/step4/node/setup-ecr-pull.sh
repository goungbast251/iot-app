#!/usr/bin/env bash
# step4.0.3 worker kubelet에 ECR 자격 증명 플러그인 설치 (WSL에서 실행)
#   worker마다: 설치 스크립트 · 설정 파일을 scp → ssh 로 sudo 실행 (한 대씩, kubelet 재시작은 Pod를 멈추지 않는다)
#   끝에 노드 3대의 kubelet 플래그와 IMDS에서 보이는 IAM 역할을 보여 준다
# 실행: bash infra/step4/node/setup-ecr-pull.sh   (레포 맨 위, WSL, 클러스터가 켜져 있어야 함)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"

for n in "${ROLE_NODES[@]}"; do
  say "$n: ecr-credential-provider $ECP_VERSION 설치"
  scp -q "$NODE_DIR/install-ecr-provider.sh" "$NODE_DIR/credential-provider-config.yaml" "$n:"
  # shellcheck disable=SC2029  # ECP_VERSION은 WSL 쪽 값을 보낸다
  ssh "$n" "sudo ECP_VERSION=$ECP_VERSION bash install-ecr-provider.sh"
done

say "확인: 노드별 kubelet 플래그 · IMDS에서 보이는 IAM 역할 (노드 자신이 보는 것)"
printf '%-8s %-30s %s\n' "NODE" "KUBELET 플래그" "IAM 역할 (IMDS)"
for n in cp worker1 worker2; do
  ssh "$n" 'bash -s' <<'NODE' | { read -r flag role; printf '%-8s %-30s %s\n' "$n" "$flag" "$role"; }
flag=$(ps -o args= -C kubelet | grep -q -- --image-credential-provider-config && echo "있음" || echo "없음")
# 역할을 붙인 직후에는 IMDS에 자격 증명이 늦게 나타날 수 있다 → 역할이 보일 때까지 최대 30초 (역할 없는 노드는 404 → 없음)
role=""
for i in $(seq 1 15); do
  t=$(curl -s -m 2 -X PUT -H 'X-aws-ec2-metadata-token-ttl-seconds: 60' http://169.254.169.254/latest/api/token)
  out=$(curl -s -m 2 -w '\n%{http_code}' -H "X-aws-ec2-metadata-token: $t" http://169.254.169.254/latest/meta-data/iam/security-credentials/)
  [ "${out##*$'\n'}" = 200 ] && { role=${out%$'\n'*}; break; }
  [ "$flag" = "없음" ] && break   # 플러그인이 없는 노드(cp)는 기다리지 않는다
  sleep 2
done
echo "$flag ${role:-없음}"
NODE
done

say "완료"
echo "다음: 안내서 5장 (ecr-pull-test.sh 로 테스트 Pod pull)"
