{{/* 공통 라벨 (원시 매니페스트와 같은 두 개만. Helm이 설치 때 managed-by · release 주석을 따로 붙인다) */}}
{{- define "iot.labels" -}}
app.kubernetes.io/name: {{ . }}
app.kubernetes.io/part-of: iot
{{- end }}

{{/* 이미지 주소: <registry>/<이름>:<tag>
     step4.0.4: registry(ECR 주소 = 계정 ID)는 chart에 두지 않는다 → infra/step4/deploy/helm-upgrade.sh 가 --set 으로 넣는다 */}}
{{- define "iot.registry" -}}
{{ required "image.registry가 비어 있다: bash infra/step4/deploy/helm-upgrade.sh 로 배포한다 (ECR 주소는 계정 ID라 chart 밖)" .Values.image.registry }}
{{- end }}

{{- define "iot.image" -}}
{{ include "iot.registry" .root }}/{{ .image }}:{{ .root.Values.image.tag }}
{{- end }}

{{/* 3.9 무중단 롤링 (Deployment spec) */}}
{{- define "iot.rollout" -}}
strategy:
  type: RollingUpdate
  rollingUpdate:
    maxUnavailable: {{ .Values.rollout.maxUnavailable }}
    maxSurge: {{ .Values.rollout.maxSurge }}
minReadySeconds: {{ .Values.rollout.minReadySeconds }}
progressDeadlineSeconds: {{ .Values.rollout.progressDeadlineSeconds }}
revisionHistoryLimit: {{ .Values.rollout.revisionHistoryLimit }}
{{- end }}

{{/* 3.10 노드마다 1개씩. 인자: dict "root" $ "name" 앱이름 */}}
{{- define "iot.spread" -}}
{{- if .root.Values.spread.enabled }}
topologySpreadConstraints:
  - topologyKey: kubernetes.io/hostname
    maxSkew: 1
    whenUnsatisfiable: DoNotSchedule
    nodeTaintsPolicy: Honor
    matchLabelKeys: [pod-template-hash]
    labelSelector:
      matchLabels:
        app.kubernetes.io/name: {{ .name }}
{{- end }}
{{- end }}

{{/* 3.11 전용 SA · 토큰 끔 + Pod 보안 */}}
{{- define "iot.podSecurity" -}}
serviceAccountName: {{ . }}
automountServiceAccountToken: false
securityContext:
  runAsNonRoot: true
  seccompProfile:
    type: RuntimeDefault
{{- end }}

{{/* 컨테이너 보안 (모든 컨테이너 같음) */}}
{{- define "iot.containerSecurity" -}}
securityContext:
  allowPrivilegeEscalation: false
  readOnlyRootFilesystem: true
  capabilities:
    drop: ["ALL"]
{{- end }}

{{/* 앱 키 Secret (step3만). 인자: dict "root" $ "secret" 이름 */}}
{{- define "iot.awsSecretRef" -}}
{{- if .root.Values.aws.useSecret -}}
- secretRef:
    name: {{ .secret }}
{{- end }}
{{- end }}

{{/* DynamoDB 시작 전 확인 init container (dashboard-api · sensor-worker, 3.6). 인자: dict "root" $ "app" 앱값 */}}
{{- define "iot.checkDynamodb" -}}
- name: check-dynamodb
  image: {{ include "iot.image" (dict "root" .root "image" .app.image) }}
  resources:
    {{- toYaml .app.resources | nindent 4 }}
  command:
    - python
    - -c
    - |
      import os, boto3
      table = boto3.resource("dynamodb").Table(os.environ.get("TABLE_PREFIX", "iot_") + "thresholds")
      item = table.get_item(Key={"sensor_type": "temp"}).get("Item")
      assert item, f"{table.name} 에 temp 항목이 없다 (3.5 seed 확인)"
      print(f"DynamoDB OK: {table.name} temp crit_high={item['crit_high']}", flush=True)
  envFrom:
    - configMapRef:
        name: iot-app-config
    {{- with include "iot.awsSecretRef" (dict "root" .root "secret" .app.secretName) }}{{ . | nindent 4 }}{{ end }}
  {{- include "iot.containerSecurity" . | nindent 2 }}
{{- end }}
