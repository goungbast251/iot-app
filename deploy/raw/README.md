# deploy/raw — 원시 매니페스트 (step3.6 ~ 3.11)

**step3.13부터 앱은 Helm chart(release `iot`)로 배포한다.** chart는 3.13 ~ 4.0.4 `deploy/charts/iot-app` → **4.0.5부터 `iot-manifests` 레포 `charts/iot-app`**. 이 폴더는 3.6 ~ 3.11 기록과
`infra/step3/check/chart-vs-raw.py`(chart 렌더링 결과와 값 비교)용으로 남긴다.

| 파일 | 3.13 이후 |
| --- | --- |
| `apps/` · `10-app-config.yaml` · `pdb/` · `gateway/httproute.yaml` | **apply 하지 않는다** (Helm이 주인. 덮으면 다음 `helm upgrade`에서 conflict) |
| `01-serviceaccounts.yaml` | 앱 SA 4개는 Helm이 주인. **`default` SA**(토큰 끔)만 여기가 원본 |
| `gateway/gateway.yaml` | EnvoyProxy · Gateway는 Helm이 주인. **GatewayClass `eg`** 만 여기가 원본 (클러스터 전체 것) |
| `00-namespace.yaml` | 여기가 원본 (chart 밖) |
| `jobs/verify.yaml` | 그대로 써도 되지만, 3.13부터는 `helm template ... --set verify.job=true --show-only templates/verify-job.yaml \| kubectl create -f -` |

chart와 이 폴더 중 한쪽만 고치면 `chart-vs-raw.py`가 "다른 값"으로 알려 준다.
