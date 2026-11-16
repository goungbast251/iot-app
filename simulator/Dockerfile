# 시뮬레이터 이미지 (가상 센서 + 시나리오 자동 검증 python -m sim.verify), step2: 가장 기본 형태
# 빌드: 레포 맨 위에서  docker build -f simulator/Dockerfile -t iot-simulator:step2 .
# 실행 중 명령(set, drop ...)을 받으므로 docker run -it 로 띄운다

FROM python:3.12
WORKDIR /app
COPY simulator/ /app/
RUN pip install -r requirements.txt
ENV PYTHONUNBUFFERED=1
CMD ["python", "-m", "sim", "--publisher", "mqtt"]
