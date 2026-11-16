# 시뮬레이터 이미지 (가상 센서 + 시나리오 자동 검증 python -m sim.verify), step2.1: root가 아닌 사용자(UID 10001)로 실행
# 빌드: 레포 맨 위에서  docker build -f simulator/Dockerfile -t iot-simulator:step2.1 .
# 실행 중 명령(set, drop ...)을 받으므로 docker run -it 로 띄운다

FROM python:3.12
WORKDIR /app
COPY simulator/ /app/
RUN pip install -r requirements.txt
ENV PYTHONUNBUFFERED=1
# step2.1: root가 아닌 전용 사용자(UID 10001)로 실행한다
#   위에서 COPY · pip install 한 파일은 root 소유로 남는다 → 이 사용자는 읽고 실행만, 고치지는 못한다
#   USER는 이름이 아니라 숫자로 적는다 → Kubernetes runAsNonRoot가 이미지만 보고 비루트인지 판단할 수 있다
RUN useradd --uid 10001 --user-group --create-home --shell /usr/sbin/nologin app
# --publisher file(파일로 내보내기)을 고르면 /app/out/messages.jsonl에 쓴다 → 이 폴더만 쓸 수 있게
RUN mkdir -p /app/out && chown 10001:10001 /app/out
USER 10001
CMD ["python", "-m", "sim", "--publisher", "mqtt"]
