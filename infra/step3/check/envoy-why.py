#!/usr/bin/env python3
"""step3.10 9.4.5: probe-loop 실패 요청을 Envoy 접근 로그에서 찾아, 어느 Pod로 갔고 그 Pod가 그때 어떤 상태였는지 보여 준다.

사용: python3 infra/step3/check/envoy-why.py <이름표>
  읽는 파일
    /tmp/probe-<이름표>.log   probe-loop 출력 (실패 줄 끝의 #번호)
    /tmp/ev-<이름표>/*.log    evwatch가 모은 Envoy Pod별 로그 (kubectl logs -f)
    /tmp/ev-<이름표>/pods.log evwatch가 모은 앱 Pod 변화 (kubectl get -w, 앞에 한국 시각)
  찾는 법
    1) User-Agent가 probe-loop/<이름표>/<번호>인 접근 로그 줄 (probe-loop가 요청마다 붙인다)
    2) 없으면 같은 경로 · 실패 시각 2.5초 안쪽에 시작한 요청 중 200이 아닌 것
"""

from __future__ import annotations

import json
import re
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

KST = timezone(timedelta(hours=9))
FAIL_RE = re.compile(r"^(\d\d:\d\d:\d\d\.\d{3})\s+실패\s+(\S+)\s+(\d{3})(?:\s+#(\d+))?")
IP_RE = re.compile(r"\b(\d{1,3}(?:\.\d{1,3}){3})\b")


def kst_time(day: datetime, hms: str) -> datetime:
    h, m, s = hms.split(":")
    sec, ms = s.split(".")
    return day.replace(hour=int(h), minute=int(m), second=int(sec), microsecond=int(ms) * 1000)


def load_failures(path: Path, day: datetime) -> list[dict]:
    out = []
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        m = FAIL_RE.match(line)
        if m:
            out.append({"t": kst_time(day, m.group(1)), "path": m.group(2), "code": m.group(3), "n": m.group(4)})
    return out


def load_access(evdir: Path) -> list[dict]:
    rows = []
    for f in sorted(evdir.glob("*.log")):
        if f.name == "pods.log":
            continue
        for line in f.read_text(encoding="utf-8", errors="replace").splitlines():
            line = line.strip()
            if not line.startswith("{"):
                continue
            try:
                d = json.loads(line)
            except json.JSONDecodeError:
                continue
            st = d.get("start_time")
            if not st:
                continue
            try:
                t = datetime.fromisoformat(st.replace("Z", "+00:00")).astimezone(KST)
            except ValueError:
                continue
            d["_t"] = t
            d["_envoy"] = f.stem
            rows.append(d)
    return rows


def load_pods(path: Path, day: datetime) -> list[tuple[datetime, str, str, str]]:
    """(시각, Pod 이름, 상태, IP) 목록."""
    out = []
    if not path.exists():
        return out
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        parts = line.split()
        if len(parts) < 4 or not re.match(r"\d\d:\d\d:\d\d\.\d{3}$", parts[0]):
            continue
        ip = IP_RE.search(" ".join(parts[2:]))
        out.append((kst_time(day, parts[0]), parts[1], parts[3], ip.group(1) if ip else ""))
    return out


def pod_state(pods, ip: str, at: datetime) -> tuple[str, str]:
    """그 IP를 가졌던 Pod 이름과, 그 시각 직전에 기록된 상태(+ 처음 Terminating이 된 시각)."""
    hits = [p for p in pods if p[3] == ip]
    if not hits:
        return "?", "pods.log에 없음"
    name = hits[-1][1]
    mine = [p for p in pods if p[1] == name]
    before = [p for p in mine if p[0] <= at]
    state = before[-1][2] if before else "(아직 기록 전)"
    term = next((p[0] for p in mine if p[2] == "Terminating"), None)
    if term:
        dt = (at - term).total_seconds()
        if dt >= 0:
            state = f"Terminating 된 지 {dt:.1f}초"
        else:
            state += f" · {-dt:.1f}초 뒤 Terminating"
    return name, state


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    label = sys.argv[1]
    probe = Path(f"/tmp/probe-{label}.log")
    evdir = Path(f"/tmp/ev-{label}")
    if not probe.exists() or not evdir.is_dir():
        print(f"파일이 없다: {probe} 또는 {evdir}/")
        return 2
    day = datetime.fromtimestamp(probe.stat().st_mtime, KST)
    fails = load_failures(probe, day)
    access = load_access(evdir)
    pods = load_pods(evdir / "pods.log", day)
    envoys = sorted({r["_envoy"] for r in access})
    print(f"== envoy-why ({label}) : 실패 {len(fails)}건 · 접근 로그 {len(access)}줄 (Envoy {len(envoys)}개: {' '.join(envoys)}) · Pod 변화 {len(pods)}줄")
    if not access:
        print("접근 로그가 한 줄도 없다 → 9.4.5.1 로그 확인부터 (Envoy 접근 로그가 꺼져 있거나 evwatch가 못 붙었다)")
        return 1
    has_ua = any("user-agent" in r for r in access)
    # 모은 로그가 이번 요청을 빠짐없이 담았는지: 이 이름표의 User-Agent 줄 수 / probe-loop 요청 수
    m = re.search(r"^합계\s+요청 (\d+)", probe.read_text(encoding="utf-8", errors="replace"), re.MULTILINE)
    sent = int(m.group(1)) if m else 0
    if has_ua and sent:
        got = sum(1 for r in access if str(r.get("user-agent", "")).startswith(f"probe-loop/{label}/"))
        pct = got * 100 / sent
        print(f"로그에서 찾은 이번 요청 {got} / 보낸 요청 {sent} ({pct:.1f}%)"
              + ("" if pct >= 99 else "  ← 빠진 요청이 있다: evwatch가 일부 Envoy에 늦게 붙었다 (실패가 그 안에 있었으면 '로그에 없음'으로 나온다)"))
    if not has_ua:
        print("(접근 로그에 user-agent가 없어 시각 · 경로로 찾는다)")
    if not fails:
        print("(실패 없음)")
    for f in fails:
        cand = []
        if has_ua and f["n"]:
            ua = f"probe-loop/{label}/{f['n']}"
            cand = [r for r in access if r.get("user-agent") == ua]
        if not cand:
            lo = f["t"] - timedelta(seconds=2.5)
            cand = [r for r in access
                    if r.get("x-envoy-origin-path") == f["path"] and lo <= r["_t"] <= f["t"]
                    and str(r.get("response_code")) != "200"]
        head = f"{f['t']:%H:%M:%S.%f}"[:-3] + f"  실패  {f['path']}  {f['code']}  #{f['n'] or '-'}"
        if not cand:
            print(f"\n{head}\n  → Envoy 로그에 없음 (요청이 Envoy까지 가지 못했거나, 로그를 모으기 전에 Envoy Pod가 사라졌다)")
            continue
        for r in cand:
            up = r.get("upstream_host") or "-"
            ip = up.split(":")[0] if up != "-" else ""
            name, state = pod_state(pods, ip, r["_t"]) if ip else ("-", "-")
            print(f"\n{head}")
            print(f"  Envoy {r['_envoy']}  시작 {r['_t']:%H:%M:%S.%f}"[:-3]
                  + f"  응답 {r.get('response_code')}  flags {r.get('response_flags')}  {r.get('duration')}ms")
            print(f"  details {r.get('response_code_details')}  종료 {r.get('connection_termination_details')}  "
                  f"upstream 실패 이유 {r.get('upstream_transport_failure_reason')}")
            print(f"  → upstream {up}  = {name}  ({state})")
    # 실패로 세지 않았어도 느렸던 요청 (1초 넘음)
    slow = [r for r in access if str(r.get("user-agent", "")).startswith(f"probe-loop/{label}/")
            and str(r.get("duration", "0")).isdigit() and int(r["duration"]) > 1000]
    if slow:
        print(f"\n== 1초 넘게 걸린 요청 {len(slow)}건")
        for r in slow[:20]:
            up = r.get("upstream_host") or "-"
            name, state = pod_state(pods, up.split(":")[0], r["_t"]) if up != "-" else ("-", "-")
            print(f"  {r['_t']:%H:%M:%S.%f}"[:-3] + f"  {r.get('x-envoy-origin-path')}  {r.get('response_code')}"
                  f"  {r.get('response_flags')}  {r.get('duration')}ms  → {up} = {name} ({state})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
