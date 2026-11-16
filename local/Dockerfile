# 로컬 도구 이미지: IoT Rule 브리지 + 초기화 · 확인 도구 (실제 AWS에서는 쓰지 않음), step2: 가장 기본 형태
# 빌드: 레포 맨 위에서  docker build -f local/Dockerfile -t iot-local:step2 .
#   브리지: docker run ... iot-local:step2                      (기본 명령)
#   도구:   docker exec tools python local/show.py state 등

FROM python:3.12
WORKDIR /app
COPY local/ /app/local/
COPY services/sensor-worker/thresholds.json /app/services/sensor-worker/thresholds.json
# moto(로컬 AWS 서버)는 컨테이너에서 쓰지 않으므로 requirements.txt 대신 두 개만 설치
RUN pip install "boto3>=1.34" "paho-mqtt>=2.1,<3"
ENV PYTHONUNBUFFERED=1
CMD ["python", "local/rule_bridge.py"]
