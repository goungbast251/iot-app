#!/usr/bin/env bash
# step4.2 StorageClass ebs 만들기 (chart 밖, kubectl로 관리)
#   1. storageclass-ebs.yaml 적용 (gp3 · 암호화 · WaitForFirstConsumer · 기본 클래스)
#   2. 기본 클래스가 ebs 하나뿐인지 확인 (둘 이상이면 storageClassName 없는 PVC가 어디로 갈지 모른다)
#   여러 번 실행해도 된다 (같은 내용이면 바뀌는 것이 없다)
# 실행: bash infra/step4/eks/setup-storage.sh   (레포 맨 위, WSL)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"

say "1/2 StorageClass $SC_NAME"
if k get storageclass "$SC_NAME" > /dev/null 2>&1; then
  k apply -f "$EKS_DIR/storageclass-ebs.yaml" > /dev/null
  echo "있음      storageclass/$SC_NAME"
else
  k apply -f "$EKS_DIR/storageclass-ebs.yaml" > /dev/null
  echo "만듦      storageclass/$SC_NAME"
fi

say "2/2 StorageClass 목록 (기본 클래스 = (default))"
k get storageclass
defaults=$(k get storageclass -o jsonpath='{range .items[?(@.metadata.annotations.storageclass\.kubernetes\.io/is-default-class=="true")]}{.metadata.name}{" "}{end}')
defaults=${defaults% }
if [ "$defaults" = "$SC_NAME" ]; then
  echo "기본 클래스 $SC_NAME 하나 → 확인"
else
  echo "기본 클래스가 '${defaults:-없음}' 이다. $SC_NAME 하나여야 한다 → 11장 (4.2 runbook)" >&2
  exit 1
fi
