#!/usr/bin/env bash
# 자동 테스트를 일회용 컨테이너 안에서 실행 (내 컴퓨터에 Python 부품을 설치하지 않아도 됨)
# 레포 맨 위에서:
#   docker run --rm -v "$PWD":/src:ro -w /src python:3.12-slim bash docker/test.sh
set -e
export PYTHONDONTWRITEBYTECODE=1
echo "부품 설치 중 (1분쯤)..."
pip install -q --root-user-action=ignore --disable-pip-version-check \
  -r local/requirements.txt \
  -r simulator/requirements.txt -r simulator/requirements-dev.txt \
  -r services/sensor-worker/requirements.txt -r services/sensor-worker/requirements-dev.txt \
  -r services/dashboard-api/requirements.txt -r services/dashboard-api/requirements-dev.txt
T="python -m pytest -q -p no:cacheprovider"
echo "== local";          $T local/tests
echo "== simulator";      (cd simulator && $T)
echo "== sensor-worker";  (cd services/sensor-worker && $T)
echo "== dashboard-api";  (cd services/dashboard-api && $T)
echo "== schema";         python schema/validate_examples.py
