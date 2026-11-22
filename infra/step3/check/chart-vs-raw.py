#!/usr/bin/env python3
"""step3.13 Helm chart 렌더링 결과가 원시 매니페스트(deploy/raw/)와 같은지 비교한다 (WSL에서 실행)

  ssh cp "helm template iot k8s/charts/iot-app -n iot" > /tmp/chart.yaml
  ssh cp "helm template iot k8s/charts/iot-app -n iot --set verify.job=true --show-only templates/verify-job.yaml" >> /tmp/chart.yaml
  .venv/bin/python infra/step3/check/chart-vs-raw.py /tmp/chart.yaml

- 주석 · 키 순서 · 공백은 보지 않고 값만 비교한다 (YAML로 읽어서)
- chart에 일부러 더한 것은 빼고 비교한다: Deployment Pod 템플릿의 checksum/config 주석
- 일부러 chart 밖에 둔 것(네임스페이스 · default SA · GatewayClass)은 "원시에만" 목록에 나온다
- 끝줄 "다른 값 0" 이면 같다
"""
import glob
import sys
from pathlib import Path

import yaml

RAW = Path(__file__).resolve().parents[3] / "deploy" / "raw"
CHART_OUTSIDE = {("Namespace", "", "iot"), ("ServiceAccount", "iot", "default"), ("GatewayClass", "", "eg")}


def load(texts):
    out = {}
    for text in texts:
        for o in yaml.safe_load_all(text):
            if not o:
                continue
            m = o["metadata"]
            out[(o["kind"], m.get("namespace", ""), m.get("name") or m.get("generateName"))] = o
    return out


def diff(a, b, path, found):
    if type(a) is not type(b):
        found.append(f"다른 종류  {path}: 원시 {a!r:.60} / chart {b!r:.60}")
    elif isinstance(a, dict):
        for k in sorted(set(a) | set(b), key=str):
            if k not in b:
                found.append(f"원시에만  {path}/{k}")
            elif k not in a:
                found.append(f"chart에만 {path}/{k}")
            else:
                diff(a[k], b[k], f"{path}/{k}", found)
    elif isinstance(a, list):
        if len(a) != len(b):
            found.append(f"개수 다름 {path}: 원시 {len(a)} / chart {len(b)}")
        for i, (x, y) in enumerate(zip(a, b)):
            diff(x, y, f"{path}[{i}]", found)
    elif a != b:
        found.append(f"값 다름   {path}: 원시 {a!r:.60} / chart {b!r:.60}")


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    raw = load(Path(p).read_text() for p in sorted(glob.glob(str(RAW / "**" / "*.yaml"), recursive=True)))
    chart = load([Path(sys.argv[1]).read_text()])

    added = 0
    for o in chart.values():
        if o["kind"] == "Deployment":
            ann = o["spec"]["template"]["metadata"].pop("annotations", {}) or {}
            added += len([k for k in ann if k.startswith("checksum/")])

    raw_only = sorted(set(raw) - set(chart))
    chart_only = sorted(set(chart) - set(raw))
    found = []
    for key in sorted(set(raw) & set(chart)):
        diff(raw[key], chart[key], "/".join(key), found)

    print(f"원시 {len(raw)}개 · chart {len(chart)}개 · 둘 다 {len(set(raw) & set(chart))}개 (chart가 더한 checksum 주석 {added}개는 빼고 비교)")
    for k in raw_only:
        print(f"  원시에만: {'/'.join(k)}" + ("   (chart 밖, 일부러)" if k in CHART_OUTSIDE else "   ← chart에 빠짐!"))
    for k in chart_only:
        print(f"  chart에만: {'/'.join(k)}   ← 원시에 없음!")
    for line in found:
        print("  " + line)
    bad = len(found) + len([k for k in raw_only if k not in CHART_OUTSIDE]) + len(chart_only)
    print(f"다른 값 {bad}")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
