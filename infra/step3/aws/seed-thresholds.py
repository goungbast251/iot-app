"""iot_thresholds 초기값을 실제 AWS DynamoDB에 넣는다 (step3.5).

local/init_aws.py 의 seed_thresholds()를 그대로 쓴다 (같은 파일 · 같은 규칙: 없는 타입만 넣고, 손으로 바꾼 값은 덮어쓰지 않는다).
init_aws.py 의 main()은 로컬 전용이라(AWS_ENDPOINT_URL이 비면 거부) 부르지 않는다.

사용: python infra/step3/aws/seed-thresholds.py   (레포 맨 위, .venv 에서. create-resources.sh가 부른다)
"""

from __future__ import annotations

import os
import sys
from pathlib import Path

import boto3

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "local"))
from init_aws import THRESHOLDS_FILE, seed_thresholds  # noqa: E402


def main() -> int:
    if os.getenv("AWS_ENDPOINT_URL"):
        print("AWS_ENDPOINT_URL이 설정돼 있다 (로컬 설정). 새 터미널에서 다시 실행한다.", file=sys.stderr)
        return 2
    table_name = os.getenv("TABLE_PREFIX", "iot_") + "thresholds"
    table = boto3.resource("dynamodb").Table(table_name)
    added = seed_thresholds(table, THRESHOLDS_FILE)
    total = len(table.scan(ProjectionExpression="sensor_type")["Items"])
    print(f"{table_name}: 새로 넣음 {added}건, 전체 {total}건")
    return 0


if __name__ == "__main__":
    sys.exit(main())
