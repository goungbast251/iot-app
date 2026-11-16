# dashboard-api 이미지 (step2: 가장 기본 형태)
# 일부러 고치지 않은 것: root로 실행(→ step2.1), 명령 순서 · 캐시(→ step2.2), 바탕 이미지 · 크기(→ step2.3)
# 빌드: 레포 맨 위에서  docker build -f services/dashboard-api/Dockerfile -t iot-dashboard-api:step2 .

FROM python:3.12
WORKDIR /app
COPY services/dashboard-api/ /app/
RUN pip install -r requirements.txt
ENV PYTHONUNBUFFERED=1
EXPOSE 8000
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://localhost:8000/healthz', timeout=3)"
# --host 0.0.0.0: 컨테이너 밖(다른 컨테이너 · 내 컴퓨터)에서 들어올 수 있게 모든 주소에서 받는다
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]
