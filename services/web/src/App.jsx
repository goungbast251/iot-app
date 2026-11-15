import { useMemo, useState } from "react";
import EventList from "./components/EventList.jsx";
import RackPanel from "./components/RackPanel.jsx";
import ReadingsChart from "./components/ReadingsChart.jsx";
import StatusIcon from "./components/StatusIcon.jsx";
import { TYPE_KO, fmtAgo, fmtValue, rackOf, sortUnits, unit, useNow, usePoll } from "./lib.js";

const RANGES = [5, 15, 60];

function summarySentence(summary, sensors) {
  if (!summary) return "센서 상태를 불러오는 중입니다.";
  if (summary.total === 0) return "아직 들어온 센서 데이터가 없습니다. 시뮬레이터를 실행하세요.";
  const live = sensors.filter((s) => s.connection !== "offline");
  const parts = [];
  const crit = live.filter((s) => s.level === "crit").length;
  const warn = live.filter((s) => s.level === "warn").length;
  if (crit) parts.push(`위험 ${crit}개`);
  if (warn) parts.push(`경고 ${warn}개`);
  if (summary.stale) parts.push(`응답 지연 ${summary.stale}개`);
  if (summary.offline) parts.push(`응답 없음 ${summary.offline}개`);
  if (!parts.length) return `센서 ${summary.total}개 모두 정상입니다.`;
  return `센서 ${summary.total}개 중 ${parts.join(", ")}`;
}

export default function App() {
  const sensorsQ = usePoll("/api/sensors", 3000);
  const eventsQ = usePoll("/api/anomalies?hours=24", 10000);
  const now = useNow();
  const [selectedId, setSelectedId] = useState(null);
  const [minutes, setMinutes] = useState(15);

  const sensors = sensorsQ.data?.sensors ?? [];
  const summary = sensorsQ.data?.summary;

  const racks = useMemo(() => {
    const by = new Map();
    for (const s of sensors) {
      const r = rackOf(s.sensor_id);
      if (!by.has(r)) by.set(r, []);
      by.get(r).push(s);
    }
    return [...by.entries()].sort(([a], [b]) => a.localeCompare(b));
  }, [sensors]);

  // 선택이 없으면 알림 중인 센서 → 없으면 첫 랙의 맨 위 센서(온도)
  const rackOrder = racks.flatMap(([, list]) => sortUnits(list));
  const selected =
    sensors.find((s) => s.sensor_id === selectedId) ??
    rackOrder.find((s) => s.alert_level !== "ok") ??
    rackOrder[0];

  const ago = sensorsQ.lastOkAt ? (now - sensorsQ.lastOkAt) / 1000 : null;
  const sentence = summarySentence(summary, sensors);
  const worst = summary?.pipeline_down ? "offline" : sensors.some((s) => s.connection !== "offline" && s.level === "crit") ? "crit"
    : sensors.some((s) => s.connection !== "offline" && s.level === "warn") ? "warn" : "ok";

  return (
    <div className="page">
      <header className="masthead">
        <h1>데이터센터 센서 모니터링</h1>
        <p className={`freshness${sensorsQ.error ? " is-error" : ""}`} aria-live="polite">
          {sensorsQ.error
            ? `대시보드 API 연결 실패${ago != null ? `, 마지막 갱신 ${fmtAgo(ago)}` : ""}`
            : ago != null ? `${fmtAgo(ago)} 갱신` : "연결 중"}
        </p>
      </header>

      <p className={`headline h-${worst}`} aria-live="polite">
        {summary && <StatusIcon kind={worst} />}
        {sentence}
      </p>

      {sensorsQ.error && !sensorsQ.data && (
        <div className="banner b-error" role="alert">
          <strong>dashboard-api에 연결할 수 없습니다.</strong>
          <span>{sensorsQ.error.message}. dashboard-api가 :8000에서 실행 중인지 확인하세요 (local/README.md 실행 4번).</span>
        </div>
      )}
      {summary?.pipeline_down && (
        <div className="banner b-offline" role="alert">
          <strong>모든 센서에서 {summary.offline_after_seconds}초 넘게 데이터가 오지 않습니다.</strong>
          <span>센서 6개가 동시에 고장 날 가능성은 낮습니다. 수집 경로를 먼저 확인하세요: 시뮬레이터(게이트웨이) → 브로커(IoT Core) → 브리지(IoT Rule) → SQS → sensor-worker.</span>
        </div>
      )}

      <main className="layout">
        <div className="racks">
          {racks.map(([rack, list]) => (
            <RackPanel key={rack} rack={rack} sensors={list} selectedId={selected?.sensor_id} onSelect={setSelectedId} />
          ))}
        </div>

        <div className="side">
          {selected && (
            <section className="detail" aria-labelledby="detail-title">
              <div className="detail-head">
                <h2 id="detail-title">
                  {TYPE_KO[selected.sensor_type] ?? selected.sensor_type} {selected.sensor_id}
                  <span className="detail-now">지금 {fmtValue(selected.value, selected.sensor_type)}{unit(selected.unit)}</span>
                </h2>
                <div className="range" role="group" aria-label="그래프 기간">
                  {RANGES.map((m) => (
                    <button key={m} type="button" aria-pressed={minutes === m} onClick={() => setMinutes(m)}>
                      {m}분
                    </button>
                  ))}
                </div>
              </div>
              <ReadingsChart sensor={selected} minutes={minutes} />
            </section>
          )}

          <section className="history" aria-labelledby="events-title">
            <h2 id="events-title">최근 24시간 이상징후</h2>
            <EventList items={eventsQ.data?.items} onSelect={setSelectedId} />
          </section>
        </div>
      </main>
    </div>
  );
}
