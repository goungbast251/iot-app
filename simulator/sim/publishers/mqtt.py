"""MQTT 발행 (paho-mqtt 2.x).

- 인증서 3개(CA, 인증서, 키)가 있으면 mTLS → AWS IoT Core (포트 8883)
- 없으면 평문 → 로컬 브로커 (Mosquitto 등, 포트 1883)
- QoS 1: 최소 1번 전달. 중복은 worker의 seq 조건부 쓰기가 걸러낸다.
- 연결이 끊긴 동안 QoS 1 메시지는 클라이언트 큐에 쌓였다가 재연결 후 전송된다.
"""

from __future__ import annotations

import logging
import ssl
import threading

import paho.mqtt.client as mqtt

from ..config import MqttSettings
from .base import Publisher

log = logging.getLogger(__name__)

QOS = 1
CONNECT_TIMEOUT_S = 15
MAX_QUEUED = 10_000


class MqttPublisher(Publisher):
    def __init__(self, settings: MqttSettings):
        self.settings = settings
        self._connected = threading.Event()
        self._last_info: mqtt.MQTTMessageInfo | None = None

        c = mqtt.Client(
            callback_api_version=mqtt.CallbackAPIVersion.VERSION2,
            client_id=settings.client_id,
            protocol=mqtt.MQTTv311,
        )
        c.on_connect = self._on_connect
        c.on_disconnect = self._on_disconnect
        c.reconnect_delay_set(min_delay=1, max_delay=30)
        c.max_queued_messages_set(MAX_QUEUED)
        if settings.use_tls:
            c.tls_set(
                ca_certs=settings.ca_path,
                certfile=settings.cert_path,
                keyfile=settings.key_path,
                tls_version=ssl.PROTOCOL_TLS_CLIENT,
            )
        self._client = c

    # --- 콜백 ---
    def _on_connect(self, client, userdata, flags, reason_code, properties):
        if reason_code.is_failure:
            log.error("MQTT 연결 거부: %s", reason_code)
            return
        log.info("MQTT 연결됨: %s:%s (TLS=%s)", self.settings.host, self.settings.port, self.settings.use_tls)
        self._connected.set()

    def _on_disconnect(self, client, userdata, flags, reason_code, properties):
        self._connected.clear()
        if reason_code != 0:
            log.warning("MQTT 연결 끊김 (%s) — 자동 재연결 시도", reason_code)

    # --- Publisher ---
    def connect(self) -> None:
        s = self.settings
        self._client.connect_async(s.host, s.port, keepalive=60)
        self._client.loop_start()
        if not self._connected.wait(CONNECT_TIMEOUT_S):
            self._client.loop_stop()
            raise ConnectionError(
                f"{CONNECT_TIMEOUT_S}초 안에 {s.host}:{s.port}에 연결하지 못했습니다 "
                "(엔드포인트, 포트, 인증서, IoT 정책의 client ID를 확인하세요)"
            )

    def publish(self, topic: str, payload: bytes) -> None:
        info = self._client.publish(topic, payload, qos=QOS)
        if info.rc == mqtt.MQTT_ERR_QUEUE_SIZE:
            log.error("발행 큐가 가득 찼습니다 (%d건). 메시지를 버립니다: %s", MAX_QUEUED, topic)
            return
        self._last_info = info

    def close(self) -> None:
        if self._last_info is not None:
            try:
                self._last_info.wait_for_publish(timeout=5)
            except (RuntimeError, ValueError):
                pass
        self._client.disconnect()
        self._client.loop_stop()
