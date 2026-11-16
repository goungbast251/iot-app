# dashboard-api 이미지
# step2.1: root가 아닌 사용자(UID 10001)로 실행
# step2.2: 명령 순서 — 잘 안 바뀌는 것(사용자 · 부품 목록 · 설치)을 위로, 자주 바뀌는 소스를 아래로
# 일부러 고치지 않은 것: 바탕 이미지 · 크기(→ step2.3)
# 빌드: 레포 맨 위에서  docker build -f services/dashboard-api/Dockerfile -t iot-dashboard-api:step2.2 .

FROM python:3.12
WORKDIR /app
ENV PYTHONUNBUFFERED=1
EXPOSE 8000

# step2.1: root가 아닌 전용 사용자(UID 10001). step2.2: 바뀔 일이 없으므로 맨 위로 올림
RUN useradd --uid 10001 --user-group --create-home --shell /usr/sbin/nologin app

# step2.2: 부품 목록만 먼저 복사해 설치 → 소스만 고치면 이 두 줄은 CACHED(다시 하지 않음)
COPY services/dashboard-api/requirements.txt /app/requirements.txt
RUN pip install -r requirements.txt

# 자주 바뀌는 소스는 설치 뒤에 복사한다 (root 소유 → app 사용자는 읽기만)
COPY services/dashboard-api/ /app/

# USER는 이름이 아니라 숫자로 적는다 → Kubernetes runAsNonRoot가 이미지만 보고 비루트인지 판단할 수 있다
USER 10001
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://localhost:8000/healthz', timeout=3)"
# --host 0.0.0.0: 컨테이너 밖(다른 컨테이너 · 내 컴퓨터)에서 들어올 수 있게 모든 주소에서 받는다
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]
