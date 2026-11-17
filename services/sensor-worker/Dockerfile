# sensor-worker 이미지
# step2.1: root가 아닌 사용자(UID 10001)로 실행
# step2.2: ① 명령 순서 — 잘 안 바뀌는 것(사용자 · 부품 목록 · 설치 · 스키마)을 위로, 자주 바뀌는 소스를 아래로
#          ② 빌드 캐시 마운트 — pip가 내려받은 파일을 빌드 사이에 다시 씀
# step2.3: ① 바탕 이미지 python:3.12(Debian 전체판) → python:3.12-alpine (작은 리눅스 Alpine + Python)
# 빌드: 레포 맨 위에서  docker build -f services/sensor-worker/Dockerfile -t iot-sensor-worker:step2.3 .

# 바탕 이미지: Alpine + Python 3.12 (step2.3 ①, 공식 기본판 1.6GB → 75MB)
FROM python:3.12-alpine

# 이후 명령의 기준 폴더. 없으면 만든다
WORKDIR /app

# 기본 설정값. docker run --env-file / -e 로 덮어쓸 수 있다
ENV SCHEMA_PATH=/app/schema/telemetry.v1.json \
    WORKER_HTTP_PORT=8081 \
    PYTHONUNBUFFERED=1

# 이 컨테이너가 쓰는 포트를 적어 둔다 (문서 역할. 실제로 여는 것은 docker run -p)
EXPOSE 8081

# step2.1: root가 아닌 전용 사용자(UID 10001). step2.2: 바뀔 일이 없으므로 맨 위로 올림
#   step2.3 ①: Alpine에는 useradd가 없다 → adduser -D(비밀번호 없음) -u 10001. 같은 이름의 그룹도 함께 생긴다
RUN adduser -D -u 10001 -s /sbin/nologin app

# step2.2: 부품 목록만 먼저 복사해 설치한다
#   Docker는 COPY한 파일 내용이 그대로면 아래 RUN을 다시 하지 않고 저장해 둔 결과(CACHED)를 쓴다
#   → 소스만 고치면 설치를 건너뛴다
COPY services/sensor-worker/requirements.txt /app/requirements.txt
# step2.2 ②: 빌드 캐시 마운트 — pip가 내려받은 파일을 이미지 밖(BuildKit 캐시)에 두고 다음 빌드에서 다시 쓴다
#   부품 목록이 바뀌어 이 줄을 다시 해도, 이미 받은 부품은 내려받지 않는다. 캐시 폴더는 이미지에 들어가지 않는다
#   root로 실행되는 RUN이라 pip 캐시 위치가 /root/.cache/pip (그래서 USER 줄보다 위에 둔다)
RUN --mount=type=cache,target=/root/.cache/pip \
    pip install -r requirements.txt

# 메시지 스키마: 소스보다 덜 바뀌므로 먼저
COPY schema/ /app/schema/
# 앱 코드: 가장 자주 바뀌므로 맨 아래 (.dockerignore에 적은 것은 빠진다, root 소유 → app 사용자는 읽기만)
COPY services/sensor-worker/ /app/

# USER는 이름이 아니라 숫자로 적는다 → Kubernetes runAsNonRoot가 이미지만 보고 비루트인지 판단할 수 있다
USER 10001

# Docker가 30초마다 /healthz를 불러 상태를 판단한다 → docker ps에 (healthy) / (unhealthy)
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD python -c "import os,urllib.request; urllib.request.urlopen('http://localhost:%s/healthz' % os.getenv('WORKER_HTTP_PORT','8081'), timeout=3)"

# 컨테이너가 시작될 때 실행할 명령
CMD ["python", "-m", "app.main"]
