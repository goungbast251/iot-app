# step2: 가장 단순한 형태 (레이어 캐시 · 용량 최적화는 step2.5)
# 빌드: 레포 맨 위에서  docker build -f services/dashboard-api/Dockerfile -t iot-dashboard-api:step2 .
FROM python:3.12-slim
WORKDIR /app
COPY services/dashboard-api/ /app/
RUN pip install --no-cache-dir -r requirements.txt
ENV PYTHONUNBUFFERED=1
EXPOSE 8000
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]
