import StatusIcon from "./StatusIcon.jsx";
import { STATUS_KO, TYPE_KO, displayStatus, fmtAgo, fmtValue, sortUnits, unit } from "../lib.js";

// 랙 정면처럼 그린 패널. 한 줄 = 센서 하나 (랙에 꽂힌 장비 한 칸처럼)

function SensorRow({ sensor, selected, onSelect }) {
  const status = displayStatus(sensor);
  const offline = sensor.connection === "offline";
  const stale = sensor.connection === "stale";
  const label = TYPE_KO[sensor.sensor_type] ?? sensor.sensor_type;

  return (
    <button
      type="button"
      className={`unit u-${status}${selected ? " is-selected" : ""}`}
      aria-pressed={selected}
      onClick={() => onSelect(sensor.sensor_id)}
      aria-label={`${label} ${sensor.sensor_id}, ${offline ? "응답 없음" : `${fmtValue(sensor.value, sensor.sensor_type)}${unit(sensor.unit)} ${STATUS_KO[status]}`}. 그래프 보기`}
    >
      <span className="unit-name">
        <span className="unit-type">{label}</span>
        <span className="unit-id">{sensor.sensor_id}</span>
      </span>
      <span className={`unit-value${offline ? " is-dim" : ""}`}>
        {fmtValue(sensor.value, sensor.sensor_type)}
        <span className="unit-unit">{unit(sensor.unit)}</span>
      </span>
      <span className="unit-status">
        <span className={`chip c-${status}`}>
          <StatusIcon kind={status} />
          {STATUS_KO[status]}
        </span>
        {(stale || offline) && (
          <span className="unit-note">
            {stale && <StatusIcon kind="stale" />}
            마지막 수신 {fmtAgo(sensor.seconds_since_seen)}
          </span>
        )}
        {!offline && sensor.level !== "ok" && sensor.alert_level === "ok" && (
          <span className="unit-note">연속 {sensor.breach_count}회 초과, 3회면 알림</span>
        )}
      </span>
    </button>
  );
}

export default function RackPanel({ rack, sensors, selectedId, onSelect }) {
  const ordered = sortUnits(sensors);
  return (
    <section className="rack" aria-label={`랙 ${rack}`}>
      <h2 className="rack-label">랙 {rack}</h2>
      <div className="rack-bay">
        {ordered.map((s) => (
          <SensorRow key={s.sensor_id} sensor={s} selected={s.sensor_id === selectedId} onSelect={onSelect} />
        ))}
      </div>
    </section>
  );
}
