# sensor-worker 이미지 (step2.1: root가 아닌 사용자(UID 10001)로 실행)
# 일부러 고치지 않은 것: 명령 순서 · 캐시(→ step2.2), 바탕 이미지 · 크기(→ step2.3)
# 빌드: 레포 맨 위에서  docker build -f services/sensor-worker/Dockerfile -t iot-sensor-worker:step2.1 .

# 바탕 이미지: Debian + Python 3.12 (공식 기본판)
FROM python:3.12

# 이후 명령의 기준 폴더. 없으면 만든다
WORKDIR /app

# 앱 코드와 메시지 스키마를 이미지 안으로 복사 (.dockerignore에 적은 것은 빠진다)
COPY services/sensor-worker/ /app/
COPY schema/ /app/schema/

# 실행에 필요한 부품 설치
RUN pip install -r requirements.txt

# 기본 설정값. docker run --env-file / -e 로 덮어쓸 수 있다
ENV SCHEMA_PATH=/app/schema/telemetry.v1.json \
    WORKER_HTTP_PORT=8081 \
    PYTHONUNBUFFERED=1

# 이 컨테이너가 쓰는 포트를 적어 둔다 (문서 역할. 실제로 여는 것은 docker run -p)
EXPOSE 8081

# step2.1: root가 아닌 전용 사용자(UID 10001)로 실행한다
#   위에서 COPY · pip install 한 파일은 root 소유로 남는다 → 이 사용자는 읽고 실행만, 고치지는 못한다
#   USER는 이름이 아니라 숫자로 적는다 → Kubernetes runAsNonRoot가 이미지만 보고 비루트인지 판단할 수 있다
RUN useradd --uid 10001 --user-group --create-home --shell /usr/sbin/nologin app
USER 10001

# Docker가 30초마다 /healthz를 불러 상태를 판단한다 → docker ps에 (healthy) / (unhealthy)
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD python -c "import os,urllib.request; urllib.request.urlopen('http://localhost:%s/healthz' % os.getenv('WORKER_HTTP_PORT','8081'), timeout=3)"

# 컨테이너가 시작될 때 실행할 명령
CMD ["python", "-m", "app.main"]
