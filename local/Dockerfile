# 로컬 도구 이미지: IoT Rule 브리지 + 초기화 · 확인 도구 (실제 AWS에서는 쓰지 않음)
# step2.1: root가 아닌 사용자(UID 10001)로 실행
# step2.2: ① 명령 순서 — 잘 안 바뀌는 것(사용자 · 부품 목록 · 설치)을 위로, 자주 바뀌는 소스를 아래로
#          ② 빌드 캐시 마운트 — pip가 내려받은 파일을 빌드 사이에 다시 씀
# 빌드: 레포 맨 위에서  docker build -f local/Dockerfile -t iot-local:step2.2 .
#   브리지: docker run ... iot-local:step2.2                     (기본 명령)
#   도구:   docker exec tools python local/show.py state 등

FROM python:3.12
WORKDIR /app
ENV PYTHONUNBUFFERED=1

# step2.1: root가 아닌 전용 사용자(UID 10001). step2.2: 바뀔 일이 없으므로 맨 위로 올림
RUN useradd --uid 10001 --user-group --create-home --shell /usr/sbin/nologin app
# 브리지는 실행 중 /app/out/iot-rule-errors.jsonl에 쓴다 → 이 폴더만 app 사용자 것으로 미리 만든다
RUN mkdir -p /app/out && chown 10001:10001 /app/out

# step2.2: 부품 목록만 먼저 복사해 설치한다
#   Docker는 COPY한 파일 내용이 그대로면 아래 RUN을 다시 하지 않고 저장해 둔 결과(CACHED)를 쓴다
#   → 소스만 고치면 설치를 건너뛴다. 목록에는 moto(로컬 AWS 서버)가 없다 (컨테이너에서는 공개 이미지로 띄움)
COPY local/requirements-bridge.txt /app/local/requirements-bridge.txt
# step2.2 ②: 빌드 캐시 마운트 — pip가 내려받은 파일을 이미지 밖(BuildKit 캐시)에 두고 다음 빌드에서 다시 쓴다
#   부품 목록이 바뀌어 이 줄을 다시 해도, 이미 받은 부품은 내려받지 않는다. 캐시 폴더는 이미지에 들어가지 않는다
#   root로 실행되는 RUN이라 pip 캐시 위치가 /root/.cache/pip (그래서 USER 줄보다 위에 둔다)
RUN --mount=type=cache,target=/root/.cache/pip \
    pip install -r local/requirements-bridge.txt

# 자주 바뀌는 소스는 설치 뒤에 복사한다 (root 소유 → app 사용자는 읽기만)
COPY services/sensor-worker/thresholds.json /app/services/sensor-worker/thresholds.json
COPY local/ /app/local/

# USER는 이름이 아니라 숫자로 적는다 → Kubernetes runAsNonRoot가 이미지만 보고 비루트인지 판단할 수 있다
USER 10001
CMD ["python", "local/rule_bridge.py"]
