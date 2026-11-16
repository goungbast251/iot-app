# 시뮬레이터 이미지 (가상 센서 + 시나리오 자동 검증 python -m sim.verify)
# step2.1: root가 아닌 사용자(UID 10001)로 실행
# step2.2: ① 명령 순서 — 잘 안 바뀌는 것(사용자 · 부품 목록 · 설치)을 위로, 자주 바뀌는 소스를 아래로
#          ② 빌드 캐시 마운트 — pip가 내려받은 파일을 빌드 사이에 다시 씀
# 빌드: 레포 맨 위에서  docker build -f simulator/Dockerfile -t iot-simulator:step2.2 .
# 실행 중 명령(set, drop ...)을 받으므로 docker run -it 로 띄운다

FROM python:3.12
WORKDIR /app
ENV PYTHONUNBUFFERED=1

# step2.1: root가 아닌 전용 사용자(UID 10001). step2.2: 바뀔 일이 없으므로 맨 위로 올림
RUN useradd --uid 10001 --user-group --create-home --shell /usr/sbin/nologin app
# --publisher file(파일로 내보내기)을 고르면 /app/out/messages.jsonl에 쓴다 → 이 폴더만 쓸 수 있게
RUN mkdir -p /app/out && chown 10001:10001 /app/out

# step2.2: 부품 목록만 먼저 복사해 설치 → 소스만 고치면 이 두 줄은 CACHED(다시 하지 않음)
COPY simulator/requirements.txt /app/requirements.txt
# step2.2 ②: 빌드 캐시 마운트 — pip가 내려받은 파일을 이미지 밖(BuildKit 캐시)에 두고 다음 빌드에서 다시 쓴다
#   부품 목록이 바뀌어 이 줄을 다시 해도, 이미 받은 부품은 내려받지 않는다. 캐시 폴더는 이미지에 들어가지 않는다
#   root로 실행되는 RUN이라 pip 캐시 위치가 /root/.cache/pip (그래서 USER 줄보다 위에 둔다)
RUN --mount=type=cache,target=/root/.cache/pip \
    pip install -r requirements.txt

# 자주 바뀌는 소스는 설치 뒤에 복사한다 (root 소유 → app 사용자는 읽기만)
COPY simulator/ /app/

# USER는 이름이 아니라 숫자로 적는다 → Kubernetes runAsNonRoot가 이미지만 보고 비루트인지 판단할 수 있다
USER 10001
CMD ["python", "-m", "sim", "--publisher", "mqtt"]
