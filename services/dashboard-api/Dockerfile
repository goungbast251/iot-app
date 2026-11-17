# dashboard-api 이미지
# step2.1: root가 아닌 사용자(UID 10001)로 실행
# step2.2: ① 명령 순서 — 잘 안 바뀌는 것(사용자 · 부품 목록 · 설치)을 위로, 자주 바뀌는 소스를 아래로
#          ② 빌드 캐시 마운트 — pip가 내려받은 파일을 빌드 사이에 다시 씀
# step2.3: ① 바탕 이미지 python:3.12(Debian 전체판) → python:3.12-alpine (작은 리눅스 Alpine + Python)
# 빌드: 레포 맨 위에서  docker build -f services/dashboard-api/Dockerfile -t iot-dashboard-api:step2.3 .

# 바탕 이미지: Alpine + Python 3.12 (step2.3 ①, 공식 기본판 1.6GB → 75MB)
FROM python:3.12-alpine
WORKDIR /app
ENV PYTHONUNBUFFERED=1
EXPOSE 8000

# step2.1: root가 아닌 전용 사용자(UID 10001). step2.2: 바뀔 일이 없으므로 맨 위로 올림
#   step2.3 ①: Alpine에는 useradd가 없다 → adduser -D(비밀번호 없음) -u 10001. 같은 이름의 그룹도 함께 생긴다
RUN adduser -D -u 10001 -s /sbin/nologin app

# step2.2: 부품 목록만 먼저 복사해 설치 → 소스만 고치면 이 두 줄은 CACHED(다시 하지 않음)
COPY services/dashboard-api/requirements.txt /app/requirements.txt
# step2.2 ②: 빌드 캐시 마운트 — pip가 내려받은 파일을 이미지 밖(BuildKit 캐시)에 두고 다음 빌드에서 다시 쓴다
#   부품 목록이 바뀌어 이 줄을 다시 해도, 이미 받은 부품은 내려받지 않는다. 캐시 폴더는 이미지에 들어가지 않는다
#   root로 실행되는 RUN이라 pip 캐시 위치가 /root/.cache/pip (그래서 USER 줄보다 위에 둔다)
RUN --mount=type=cache,target=/root/.cache/pip \
    pip install -r requirements.txt

# 자주 바뀌는 소스는 설치 뒤에 복사한다 (root 소유 → app 사용자는 읽기만)
COPY services/dashboard-api/ /app/

# USER는 이름이 아니라 숫자로 적는다 → Kubernetes runAsNonRoot가 이미지만 보고 비루트인지 판단할 수 있다
USER 10001
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://localhost:8000/healthz', timeout=3)"
# --host 0.0.0.0: 컨테이너 밖(다른 컨테이너 · 내 컴퓨터)에서 들어올 수 있게 모든 주소에서 받는다
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]
