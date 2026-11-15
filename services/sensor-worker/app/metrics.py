from prometheus_client import Counter, Histogram

MESSAGES = Counter("sensor_worker_messages_total", "처리한 메시지 수", ["result"])
# result: processed(상태 갱신) / stale(늦은 메시지) / duplicate(같은 msg_id) / invalid(스키마 위반)

INVALID = Counter("invalid_messages_total", "스키마 위반으로 버린 메시지 수", ["reason"])
ALERTS = Counter("sensor_worker_alerts_total", "알림 이벤트 수", ["event", "level", "notified"])
FAILURES = Counter("sensor_worker_failures_total", "일시적 처리 실패 (SQS 재전달 대상)")

PROCESS_SECONDS = Histogram("sensor_worker_process_seconds", "메시지 하나 처리 시간",
                            buckets=(.005, .01, .025, .05, .1, .25, .5, 1, 2.5))
# 센서 측정 → worker 처리 완료까지 (발표용 지연 수치). 센서 시계 기준이라 시계가 틀리면 음수일 수 있음
END_TO_END_SECONDS = Histogram("sensor_worker_end_to_end_seconds", "측정 시각부터 처리 완료까지",
                               buckets=(.05, .1, .25, .5, 1, 2, 5, 10, 30, 60))
