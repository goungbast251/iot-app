import StatusIcon from "./StatusIcon.jsx";
import { EVENT_KO, LEVEL_KO, TYPE_KO, fmtClock, fmtValue, unit } from "../lib.js";

// 최근 이상징후: 발생 · 악화 · 복구를 최신순으로

export default function EventList({ items, onSelect }) {
  if (!items) return null;
  if (items.length === 0) {
    return <p className="empty">최근 24시간 동안 이상징후가 없습니다.</p>;
  }
  return (
    <ol className="events">
      {items.slice(0, 30).map((e) => {
        const kind = e.event === "resolved" ? "ok" : e.level;
        return (
          <li key={`${e.at_ms}-${e.sensor_id}-${e.event}`}>
            <time dateTime={new Date(e.at_ms).toISOString()}>{fmtClock(e.at_ms)}</time>
            <span className={`event-kind c-${kind}`}>
              <StatusIcon kind={kind} />
              {EVENT_KO[e.event]}
              {e.event !== "resolved" && ` ${LEVEL_KO[e.level]}`}
            </span>
            <button type="button" className="event-sensor" onClick={() => onSelect(e.sensor_id)}>
              {TYPE_KO[e.sensor_type] ?? e.sensor_type} {e.sensor_id}
            </button>
            <span className="event-value">
              {fmtValue(e.value, e.sensor_type)}{unit(e.unit)}
              {e.limit != null && <span className="event-limit"> 기준 {e.limit}{unit(e.unit)}</span>}
            </span>
            <span className="event-notified">{e.notified ? "알림 보냄" : "알림 생략 (5분 안 중복)"}</span>
          </li>
        );
      })}
    </ol>
  );
}
