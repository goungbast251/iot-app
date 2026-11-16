# step2: 가장 단순한 형태 (레이어 캐시 · 용량 최적화는 step2.5)
# 빌드: 레포 맨 위에서  docker build -f services/sensor-worker/Dockerfile -t iot-sensor-worker:step2 .
FROM python:3.12-slim
WORKDIR /app
COPY services/sensor-worker/ /app/
COPY schema/ /app/schema/
RUN pip install --no-cache-dir -r requirements.txt
ENV SCHEMA_PATH=/app/schema/telemetry.v1.json \
    WORKER_HTTP_PORT=8081 \
    PYTHONUNBUFFERED=1
EXPOSE 8081
CMD ["python", "-m", "app.main"]
