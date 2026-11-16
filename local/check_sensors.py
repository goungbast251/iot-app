"""대시보드가 받는 센서 연결 상태를 터미널에서 보기 (dashboard-api :8000 필요).

  python local/check_sensors.py           센서마다: ID, 연결 상태(online/stale/offline), 마지막 수신 후 지난 초
  python local/check_sensors.py summary   요약 (전체 offline이면 pipeline_down: True)
"""

from __future__ import annotations

import json
import os
import sys
import urllib.error
import urllib.request

URL = os.getenv("DASHBOARD_API_URL", "http://localhost:8000") + "/api/sensors"


def main() -> int:
    try:
        with urllib.request.urlopen(URL, timeout=5) as r:
            data = json.load(r)
    except urllib.error.HTTPError as e:
        print(f"dashboard-api 오류 {e.code}: dashboard-api 로그의 마지막 줄을 확인하세요", file=sys.stderr)
        return 1
    except OSError as e:
        print(f"dashboard-api(:8000)에 연결하지 못했습니다: {e}. dashboard-api가 켜져 있는지 확인하세요", file=sys.stderr)
        return 1
    if len(sys.argv) > 1 and sys.argv[1] == "summary":
        print(data["summary"])
    else:
        for s in data["sensors"]:
            print(s["sensor_id"], s["connection"], s["seconds_since_seen"])
    return 0


if __name__ == "__main__":
    sys.exit(main())
