# step1 로컬 환경 변수: `source local/env.local.sh`
# boto3는 AWS_ENDPOINT_URL을 표준으로 읽는다 → 앱 코드는 그대로, 실제 AWS에서는 이 값만 비우면 됨
export AWS_ENDPOINT_URL=http://localhost:5000      # moto 서버
export AWS_DEFAULT_REGION=ap-northeast-2
export AWS_ACCESS_KEY_ID=test                       # moto는 아무 값이나 받음
export AWS_SECRET_ACCESS_KEY=test

export MQTT_HOST=localhost                          # 로컬 Mosquitto
export MQTT_PORT=1883
export SIM_MQTT_HOST=$MQTT_HOST
export SIM_MQTT_PORT=$MQTT_PORT

export INGEST_QUEUE_NAME=iot-ingest-queue
export INGEST_DLQ_NAME=iot-ingest-dlq
export ALERT_TOPIC_NAME=iot-alert-topic

# sensor-worker
export ALERT_TOPIC_ARN=arn:aws:sns:ap-northeast-2:123456789012:iot-alert-topic   # moto 기본 계정 ID
export TABLE_PREFIX=iot_
export WORKER_HTTP_PORT=8081
