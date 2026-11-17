# sensor-worker 이미지
# step2.1: root가 아닌 사용자(UID 10001)로 실행
# step2.2: ① 명령 순서 — 잘 안 바뀌는 것(사용자 · 부품 목록 · 설치 · 스키마)을 위로, 자주 바뀌는 소스를 아래로
#          ② 빌드 캐시 마운트 — pip가 내려받은 파일을 빌드 사이에 다시 씀
# step2.3: ① 바탕 이미지 python:3.12(Debian 전체판) → python:3.12-alpine (작은 리눅스 Alpine + Python)
#          ② 멀티 스테이지 — 1단계(build)에서 부품을 /opt/venv에 설치하고, 2단계(실행)에는 /opt/venv와 소스만 복사
# 빌드: 레포 맨 위에서  docker build -f services/sensor-worker/Dockerfile -t iot-sensor-worker:step2.3 .

# ---------- 1단계: build (부품 설치만 하는 작업대. 이 단계는 최종 이미지에 들어가지 않는다) ----------
# 바탕 이미지: Alpine + Python 3.12 (step2.3 ①, 공식 기본판 1.6GB → 75MB)
FROM python:3.12-alpine AS build

# 부품을 넣을 가상환경(폴더 하나). --without-pip: 가상환경 안에 pip를 넣지 않는다 (실행할 때 필요 없음)
RUN python -m venv --without-pip /opt/venv

# step2.2: 부품 목록만 먼저 복사해 설치 → 소스만 고치면 설치는 CACHED
COPY services/sensor-worker/requirements.txt /tmp/requirements.txt
# step2.2 ②: 빌드 캐시 마운트 (pip가 내려받은 파일은 이미지 밖 보관함에)
# step2.3 ②: 바탕 이미지의 pip로 설치하되 --python으로 /opt/venv 안에 넣는다
RUN --mount=type=cache,target=/root/.cache/pip \
    pip --python /opt/venv/bin/python install -r /tmp/requirements.txt

# ---------- 2단계: 실행 (최종 이미지. 1단계에서 /opt/venv만 가져온다) ----------
FROM python:3.12-alpine

# 이후 명령의 기준 폴더. 없으면 만든다
WORKDIR /app

# 기본 설정값. docker run --env-file / -e 로 덮어쓸 수 있다
#   PATH 맨 앞에 /opt/venv/bin → python이 가상환경의 부품을 쓴다
ENV PATH=/opt/venv/bin:$PATH \
    SCHEMA_PATH=/app/schema/telemetry.v1.json \
    WORKER_HTTP_PORT=8081 \
    PYTHONUNBUFFERED=1

# 이 컨테이너가 쓰는 포트를 적어 둔다 (문서 역할. 실제로 여는 것은 docker run -p)
EXPOSE 8081

# step2.1: root가 아닌 전용 사용자(UID 10001). step2.2: 바뀔 일이 없으므로 맨 위로 올림
#   step2.3 ①: Alpine에는 useradd가 없다 → adduser -D(비밀번호 없음) -u 10001. 같은 이름의 그룹도 함께 생긴다
RUN adduser -D -u 10001 -s /sbin/nologin app

# step2.3 ②: 1단계에서 설치한 부품(가상환경)만 복사 — 부품 목록 파일 · pip 실행 흔적은 따라오지 않는다
COPY --from=build /opt/venv /opt/venv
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
