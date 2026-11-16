# step2: 가장 단순한 형태 (레이어 캐시 · 용량 최적화는 step2.5)
# 빌드: 레포 맨 위에서  docker build -f simulator/Dockerfile -t iot-simulator:step2 .
# 실행 중 명령(set, drop ...)을 받으므로 docker run -it 로 띄운다
FROM python:3.12-slim
WORKDIR /app
COPY simulator/ /app/
RUN pip install --no-cache-dir -r requirements.txt
ENV PYTHONUNBUFFERED=1
CMD ["python", "-m", "sim", "--publisher", "mqtt"]
