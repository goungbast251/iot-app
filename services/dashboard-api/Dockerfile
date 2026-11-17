# dashboard-api 이미지
# step2.1: root가 아닌 사용자(UID 10001)로 실행
# step2.2: ① 명령 순서 — 잘 안 바뀌는 것(사용자 · 부품 목록 · 설치)을 위로, 자주 바뀌는 소스를 아래로
#          ② 빌드 캐시 마운트 — pip가 내려받은 파일을 빌드 사이에 다시 씀
# step2.3: ① 바탕 이미지 python:3.12(Debian 전체판) → python:3.12-alpine (작은 리눅스 Alpine + Python)
#          ② 멀티 스테이지 — 1단계(build)에서 부품을 /opt/venv에 설치하고, 2단계(실행)에는 /opt/venv와 소스만 복사
# 빌드: 레포 맨 위에서  docker build -f services/dashboard-api/Dockerfile -t iot-dashboard-api:step2.3 .

# ---------- 1단계: build (부품 설치만 하는 작업대. 최종 이미지에 들어가지 않는다) ----------
# 바탕 이미지: Alpine + Python 3.12 (step2.3 ①, 공식 기본판 1.6GB → 75MB)
FROM python:3.12-alpine AS build
# 부품을 넣을 가상환경. --without-pip: 가상환경 안에 pip를 넣지 않는다 (실행할 때 필요 없음)
RUN python -m venv --without-pip /opt/venv
# step2.2: 부품 목록만 먼저 복사해 설치 → 소스만 고치면 설치는 CACHED
COPY services/dashboard-api/requirements.txt /tmp/requirements.txt
# step2.2 ②: 빌드 캐시 마운트. step2.3 ②: 바탕 이미지의 pip로 설치하되 --python으로 /opt/venv 안에 넣는다
RUN --mount=type=cache,target=/root/.cache/pip \
    pip --python /opt/venv/bin/python install -r /tmp/requirements.txt

# ---------- 2단계: 실행 (최종 이미지. 1단계에서 /opt/venv만 가져온다) ----------
FROM python:3.12-alpine
WORKDIR /app
# PATH 맨 앞에 /opt/venv/bin → python · uvicorn이 가상환경의 것을 쓴다
ENV PATH=/opt/venv/bin:$PATH \
    PYTHONUNBUFFERED=1
EXPOSE 8000

# step2.1: root가 아닌 전용 사용자(UID 10001). step2.2: 바뀔 일이 없으므로 맨 위로 올림
#   step2.3 ①: Alpine에는 useradd가 없다 → adduser -D(비밀번호 없음) -u 10001. 같은 이름의 그룹도 함께 생긴다
RUN adduser -D -u 10001 -s /sbin/nologin app

# step2.3 ②: 1단계에서 설치한 부품(가상환경)만 복사
COPY --from=build /opt/venv /opt/venv
# 자주 바뀌는 소스는 맨 아래 (root 소유 → app 사용자는 읽기만)
COPY services/dashboard-api/ /app/

# USER는 이름이 아니라 숫자로 적는다 → Kubernetes runAsNonRoot가 이미지만 보고 비루트인지 판단할 수 있다
USER 10001
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://localhost:8000/healthz', timeout=3)"
# --host 0.0.0.0: 컨테이너 밖(다른 컨테이너 · 내 컴퓨터)에서 들어올 수 있게 모든 주소에서 받는다
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]
