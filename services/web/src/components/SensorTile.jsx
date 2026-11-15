import { useEffect, useRef, useState } from "react";
import StatusIcon from "./StatusIcon.jsx";
import { STATUS_KO, displayStatus, fmtAgo, fmtClock, fmtValue, unit } from "../lib.js";

// 센서 한 칸: 지금 값 · 상태 + 최근 N분 그래프.
// 같은 열(같은 타입)은 같은 y축을 받아 랙끼리 바로 비교된다. 마우스를 올린 시각(hoverT)은 6개 그래프가 함께 쓴다.

const M = { top: 8, right: 44, bottom: 20, left: 34 };
const GAP_MS = 15_000;       // 이보다 길게 비면 선을 끊는다 (끊김이 그래프에도 보이게)
const SNAP_MS = 15_000;      // 마우스 시각에서 이만큼 안의 점만 값으로 보여준다

/** 칸에 남은 크기만큼 그래프를 그린다 (화면을 꽉 채우도록) */
function useSize(ref) {
  const [size, setSize] = useState({ w: 320, h: 168 });
  useEffect(() => {
    if (!ref.current) return undefined;
    const ro = new ResizeObserver(([e]) => setSize({
      w: Math.max(200, Math.floor(e.contentRect.width)),
      h: Math.max(130, Math.floor(e.contentRect.height)),
    }));
    ro.observe(ref.current);
    return () => ro.disconnect();
  }, [ref]);
  return size;
}

function nearest(points, t) {
  let best = null;
  for (const p of points) {
    if (!best || Math.abs(p.ts_ms - t) < Math.abs(best.ts_ms - t)) best = p;
  }
  return best && Math.abs(best.ts_ms - t) <= SNAP_MS ? best : null;
}

function MiniChart({ sensor, points, window, scale, lines, hoverT, onHover }) {
  const ref = useRef(null);
  const { w: W, h: H } = useSize(ref);
  const iw = W - M.left - M.right;
  const ih = H - M.top - M.bottom;
  const [x0, x1] = window;
  const x = (t) => M.left + ((t - x0) / (x1 - x0)) * iw;
  const y = (v) => M.top + (1 - (v - scale.lo) / (scale.hi - scale.lo)) * ih;

  let line = "";
  let area = "";
  let runStart = null;
  points.forEach((p, i) => {
    const jump = i === 0 || p.ts_ms - points[i - 1].ts_ms > GAP_MS;
    if (jump) {
      if (runStart != null) area += `L${x(points[i - 1].ts_ms).toFixed(1)},${M.top + ih}L${runStart},${M.top + ih}Z`;
      runStart = x(p.ts_ms).toFixed(1);
      area += `M${runStart},${M.top + ih}`;
    }
    const pt = `${x(p.ts_ms).toFixed(1)},${y(p.value).toFixed(1)}`;
    line += `${jump ? "M" : "L"}${pt}`;
    area += `L${pt}`;
  });
  if (points.length) area += `L${x(points[points.length - 1].ts_ms).toFixed(1)},${M.top + ih}L${runStart},${M.top + ih}Z`;

  // 기준선 라벨이 겹치지 않게 (범위가 넓어지면 30과 33이 붙음): 위아래로 벌린다
  const labelY = lines.map((l) => ({ l, y: y(l.v) })).sort((a, b) => a.y - b.y);
  for (let i = 1; i < labelY.length; i += 1) {
    const need = 11 - (labelY[i].y - labelY[i - 1].y);
    if (need > 0) {
      labelY[i - 1].y -= need / 2;
      labelY[i].y += need / 2;
    }
  }
  const labelAt = new Map(labelY.map(({ l, y: ly }) => [l, ly]));

  const last = points[points.length - 1];
  const hp = hoverT != null ? nearest(points, hoverT) : null;
  const ticksX = [x0, (x0 + x1) / 2, x1];

  function toTime(clientX) {
    const r = ref.current.getBoundingClientRect();
    const t = x0 + ((clientX - r.left - M.left) / iw) * (x1 - x0);
    return Math.min(x1, Math.max(x0, t));
  }

  function onKey(e) {
    const step = (x1 - x0) / 60;
    if (e.key === "ArrowLeft") onHover(Math.max(x0, (hoverT ?? x1) - step));
    else if (e.key === "ArrowRight") onHover(Math.min(x1, (hoverT ?? x0) + step));
    else if (e.key === "Escape") onHover(null);
    else return;
    e.preventDefault();
  }

  return (
    <div
      ref={ref}
      className="mini"
      tabIndex={0}
      role="img"
      aria-label={`${sensor.sensor_id} 최근 그래프. 방향키로 시각 이동`}
      onPointerMove={(e) => onHover(toTime(e.clientX))}
      onPointerLeave={() => onHover(null)}
      onKeyDown={onKey}
      onBlur={() => onHover(null)}
    >
      <svg width={W} height={H} aria-hidden="true" style={{ position: "absolute", inset: 0 }}>
        {scale.ticks.map((t) => (
          <g key={t}>
            <line className="grid" x1={M.left} x2={M.left + iw} y1={y(t)} y2={y(t)} />
            <text className="tick" x={M.left - 6} y={y(t)} dy="0.32em" textAnchor="end">{t}</text>
          </g>
        ))}
        {ticksX.map((t, i) => (
          <text key={t} className="tick" x={x(t)} y={H - 5} textAnchor={i === 0 ? "start" : i === 2 ? "end" : "middle"}>
            {i === 2 ? "지금" : fmtClock(t, false)}
          </text>
        ))}
        {lines.map((l) => (
          <g key={`${l.kind}${l.v}`}>
            <line className={`threshold t-${l.kind}`} x1={M.left} x2={M.left + iw} y1={y(l.v)} y2={y(l.v)} />
            <text className={`threshold-label tl-${l.kind}`} x={M.left + iw + 6} y={labelAt.get(l)} dy="0.32em">{l.v}</text>
          </g>
        ))}
        <path className="area" d={area} />
        <path className="series" d={line} />
        {hoverT != null && <line className="crosshair" x1={x(hoverT)} x2={x(hoverT)} y1={M.top} y2={M.top + ih} />}
        {(hp ?? last) && <circle className="dot" cx={x((hp ?? last).ts_ms)} cy={y((hp ?? last).value)} r="4" />}
      </svg>
      {hoverT != null && (
        <div className="readout">
          {hp ? <><strong>{fmtValue(hp.value, sensor.sensor_type)}{unit(sensor.unit)}</strong> {fmtClock(hp.ts_ms)}</> : <>{fmtClock(hoverT)} 값 없음</>}
        </div>
      )}
      {points.length === 0 && <p className="mini-empty">이 기간에 받은 값이 없습니다</p>}
    </div>
  );
}

export default function SensorTile({ sensor, points, window, scale, lines, hoverT, onHover }) {
  const status = displayStatus(sensor);
  const offline = sensor.connection === "offline";
  const stale = sensor.connection === "stale";
  return (
    <article className={`tile st-${status}${stale ? " is-stale" : ""}`} aria-label={`${sensor.sensor_id} ${STATUS_KO[status]}`}>
      <header className="tile-head">
        <span className="tile-id">{sensor.sensor_id}</span>
        <span className={`chip c-${status}`}>
          <StatusIcon kind={status} />
          {STATUS_KO[status]}
        </span>
      </header>
      <div className="tile-now">
        <span className={`tile-value${offline ? " is-dim" : ""}`}>
          {fmtValue(sensor.value, sensor.sensor_type)}
          <span className="tile-unit">{unit(sensor.unit)}</span>
        </span>
        <span className="tile-note">
          {offline || stale ? (
            <><StatusIcon kind={offline ? "offline" : "stale"} /> 마지막 수신 {fmtAgo(sensor.seconds_since_seen)}</>
          ) : sensor.alert_level !== "ok" ? (
            <>알림 중, 연속 {sensor.breach_count}회</>
          ) : sensor.level !== "ok" ? (
            <>연속 {sensor.breach_count}회 초과, 3회면 알림</>
          ) : null}
        </span>
      </div>
      <MiniChart sensor={sensor} points={points} window={window} scale={scale} lines={lines} hoverT={hoverT} onHover={onHover} />
    </article>
  );
}
