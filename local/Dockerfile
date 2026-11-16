# 로컬 도구 이미지: IoT Rule 브리지 + 초기화 · 확인 도구 (실제 AWS에서는 쓰지 않음), step2.1: root가 아닌 사용자(UID 10001)로 실행
# 빌드: 레포 맨 위에서  docker build -f local/Dockerfile -t iot-local:step2.1 .
#   브리지: docker run ... iot-local:step2.1                     (기본 명령)
#   도구:   docker exec tools python local/show.py state 등

FROM python:3.12
WORKDIR /app
COPY local/ /app/local/
COPY services/sensor-worker/thresholds.json /app/services/sensor-worker/thresholds.json
# moto(로컬 AWS 서버)는 컨테이너에서 쓰지 않으므로 requirements.txt 대신 두 개만 설치
RUN pip install "boto3>=1.34" "paho-mqtt>=2.1,<3"
ENV PYTHONUNBUFFERED=1
# step2.1: root가 아닌 전용 사용자(UID 10001)로 실행한다
#   위에서 COPY · pip install 한 파일은 root 소유로 남는다 → 이 사용자는 읽고 실행만, 고치지는 못한다
#   USER는 이름이 아니라 숫자로 적는다 → Kubernetes runAsNonRoot가 이미지만 보고 비루트인지 판단할 수 있다
RUN useradd --uid 10001 --user-group --create-home --shell /usr/sbin/nologin app
# 브리지는 실행 중 /app/out/iot-rule-errors.jsonl에 쓴다 → 이 폴더만 app 사용자 것으로 미리 만든다
RUN mkdir -p /app/out && chown 10001:10001 /app/out
USER 10001
CMD ["python", "local/rule_bridge.py"]
