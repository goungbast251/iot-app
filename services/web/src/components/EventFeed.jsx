import StatusIcon from "./StatusIcon.jsx";
import { EVENT_KO, LEVEL_KO, TYPE_KO, fmtClock, fmtValue, unit } from "../lib.js";

// 최근 이상징후: 발생 · 악화 · 복구를 최신순으로 (한 줄에 하나)

export default function EventFeed({ items }) {
  if (!items) return <p className="feed-empty">불러오는 중</p>;
  if (items.length === 0) return <p className="feed-empty">최근 24시간 동안 이상징후가 없습니다.</p>;
  return (
    <ol className="feed">
      {items.slice(0, 40).map((e) => {
        const kind = e.event === "resolved" ? "ok" : e.level;
        return (
          <li key={`${e.at_ms}-${e.sensor_id}-${e.event}`} className={`ev ev-${kind}`}>
            <span className="ev-mark"><StatusIcon kind={kind} /></span>
            <span className="ev-main">
              <span className="ev-title">
                {EVENT_KO[e.event]}{e.event !== "resolved" && ` ${LEVEL_KO[e.level]}`}
                <span className="ev-sensor">{TYPE_KO[e.sensor_type] ?? e.sensor_type} {e.sensor_id}</span>
              </span>
              <span className="ev-detail">
                {fmtValue(e.value, e.sensor_type)}{unit(e.unit)}
                {e.limit != null && `, 기준 ${e.limit}${unit(e.unit)}`}
                {e.notified ? ", 알림 보냄" : ", 알림 생략 (5분 안 중복)"}
              </span>
            </span>
            <time className="ev-time" dateTime={new Date(e.at_ms).toISOString()}>{fmtClock(e.at_ms)}</time>
          </li>
        );
      })}
    </ol>
  );
}
