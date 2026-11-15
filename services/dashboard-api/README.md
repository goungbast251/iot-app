# dashboard-api

대시보드(web)가 부르는 읽기 전용 API (FastAPI). DynamoDB를 읽기만 하고 아무것도 쓰지 않는다.
모든 경로는 `/api` 아래 (ALB가 `/api`를 이 서비스로 보냄). API 문서: `/api/docs`

## API

| API | 내용 |
|---|---|
| `GET /api/sensors` | 센서별 현재 값 · 수준 · 알림 상태 · **끊김 판정** + 요약 |
| `GET /api/readings?minutes=15` | **모든 센서**의 최근 N분 측정값 (1~60) + 임계치 + x축 범위(`from_ms`, `to_ms`). 대시보드가 6개 그래프를 요청 한 번으로 받음 |
| `GET /api/sensors/{sensor_id}/readings?minutes=60` | 센서 하나의 최근 N분 측정값 (1~60) + 그 타입의 임계치. 없는 센서 404 |
| `GET /api/anomalies?hours=24` | 최근 N시간 이상징후 (opened · escalated · resolved), 최신순 (1~72) |
| `GET /api/alerts?hours=24` | 최근 N시간 보낸 알림, 최신순 |
| `GET /api/thresholds` | 임계치 |
| `GET /healthz` | k8s 확인용 |
| `GET /metrics` | `dashboard_api_requests_total{route,status}`, `dashboard_api_request_seconds` |

### 끊김 판정 (`/api/sensors`)

죽은 센서는 값이 낮아지는 게 아니라 메시지가 안 온다 → 마지막 수신 시각(`last_seen`, 서버 기준)으로 판정한다.

| `connection` | 조건 (기본값) |
|---|---|
| `online` | 마지막 수신 ≤ 15초 전 (5초 주기 × 3) |
| `stale` | ≤ 60초 전 |
| `offline` | 60초 넘음 |

`summary.pipeline_down = true`: 모든 센서가 offline → 센서 고장이 아니라 수집 경로(게이트웨이 · IoT Core · SQS · worker) 장애일 가능성이 높다.

```json
{"summary": {"total": 6, "online": 5, "stale": 1, "offline": 0, "alerting": 1, "pipeline_down": false, ...},
 "sensors": [{"sensor_id": "temp-r01-01", "value": 35.1, "unit": "C", "level": "crit", "alert_level": "crit",
              "breach_count": 5, "connection": "online", "seconds_since_seen": 0.9, ...}]}
```

### `hours`로 받는 이유

이상징후 · 알림 테이블은 UTC 날짜(`day`)로 나뉘어 있다. KST "오늘"은 UTC로 이틀에 걸치므로, "최근 N시간"으로 받아 걸치는 날짜 파티션을 모두 조회한다.

## 환경 변수

| 변수 | 기본값 | 설명 |
|---|---|---|
| `TABLE_PREFIX` | `iot_` | |
| `STALE_AFTER_SECONDS` / `OFFLINE_AFTER_SECONDS` | `15` / `60` | 끊김 판정 기준 |
| `CORS_ORIGINS` | 없음 | 로컬 개발에서 web을 다른 포트로 띄울 때만 (예: `http://localhost:5173`). 운영은 같은 ALB라 불필요 |
| `AWS_ENDPOINT_URL` | 없음 | 로컬(moto)일 때만 |

## 실행 · 테스트

```bash
cd services/dashboard-api
uvicorn app.main:app --port 8000      # http://localhost:8000/api/docs
python -m pytest -q                   # moto로 가짜 DynamoDB를 만들어 검사, 11 passed
```
