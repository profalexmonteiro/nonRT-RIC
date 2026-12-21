#!/usr/bin/env bash
#
# fix-onap-datalayer.sh
# -----------------------------------------------------------------------------
# Restaura a CAMADA DE DADOS do ONAP/SMO (OSC dep/smo-install) quando um rebuild
# sobe os componentes de aplicação mas NÃO os sub-releases de dados:
#   - onap-strimzi        (cluster Kafka)
#   - onap-mariadb-galera (MariaDB Galera)
#   - onap-postgres       (Postgres "pgset")
# e, em consequência, corrige:
#   - CrashLoops de policy-clamp / cps-core / sdnc (dependem de Kafka/DB)
#   - CreateContainerConfigError do TEIV no namespace smo (secrets *-ku ausentes)
#   - ImagePullBackOff do minio/minio-client no smo (imagens community do MinIO
#     removidas dos registros públicos em 2025 -> repointa p/ bitnamilegacy)
#
# É IDEMPOTENTE: pode rodar de novo com segurança. A única etapa destrutiva
# (apagar PVC órfão do Galera) só roda com WIPE_STALE=1.
#
# Requisitos: helm, kubectl, yq, jq, python3, e acesso sudo (para o chown do
# hostPath do Kafka). NÃO contém senha — o sudo pede interativamente quando precisa.
#
# Uso:
#   ./fix-onap-datalayer.sh                 # aplica tudo (sem wipe destrutivo)
#   WIPE_STALE=1 ./fix-onap-datalayer.sh    # também apaga PVC órfão do Galera
#   REACTIVATE=1 ./fix-onap-datalayer.sh    # também reescala p/ 1 os componentes ONAP
#
# Variáveis opcionais: MINIO_IMG / MC_IMG (imagens do minio e do mc; default
# docker.io/bitnamilegacy/minio[-client]:latest).
# -----------------------------------------------------------------------------
set -uo pipefail

export KUBECONFIG="${KUBECONFIG:-$HOME/.kube/microk8s-nonrtric.config}"
SMO_INSTALL="${SMO_INSTALL:-$HOME/oran-sc/dep/smo-install}"
CACHE="$SMO_INSTALL/onap_oom/kubernetes/helm/plugins/deploy/cache/onap-subcharts"
OVERRIDE="$SMO_INSTALL/helm-override/default/onap-override.yaml"
NS=onap
K="kubectl --request-timeout=30s"
GLOBALS="$(mktemp /tmp/onap-globals.XXXXXX.yaml)"
WIPE_STALE="${WIPE_STALE:-0}"
REACTIVATE="${REACTIVATE:-0}"

log()  { echo -e "\n\033[1;36m### $* ###\033[0m"; }
warn() { echo -e "\033[1;33m!! $*\033[0m"; }
die()  { echo -e "\033[1;31mERRO: $*\033[0m" >&2; exit 1; }

for b in helm kubectl yq jq; do command -v "$b" >/dev/null || die "faltando binário: $b"; done
[ -d "$CACHE" ] || die "cache de subcharts não encontrado em $CACHE"
[ -f "$OVERRIDE" ] || die "override não encontrado em $OVERRIDE"

trap 'rm -f "$GLOBALS"' EXIT

# ---------------------------------------------------------------------------
log "0) Extraindo globals do ONAP (masterPassword, repository, pullPolicy)"
yq '{"global": .global}' "$OVERRIDE" > "$GLOBALS"
grep -q masterPassword "$GLOBALS" || die "não consegui extrair global.masterPassword"

deploy_comp() { # $1 = nome curto (strimzi|mariadb-galera|postgres)
  local comp="$1" rel="onap-$1"
  [ "$1" = "strimzi" ] && rel="onap-strimzi"
  log "Deploy do componente $rel"
  helm upgrade --install "$rel" "$CACHE/$comp" -n "$NS" \
      -f "$CACHE/$comp/subchart-overrides.yaml" -f "$GLOBALS" \
      || die "helm falhou para $rel"
}

wait_ready() { # $1 = pod name, $2 = timeout s
  local pod="$1" to="${2:-240}" i=0
  while [ $i -lt "$to" ]; do
    [ "$($K -n $NS get pod "$pod" -o jsonpath='{.status.containerStatuses[0].ready}' 2>/dev/null)" = "true" ] && { echo "  $pod Ready"; return 0; }
    sleep 5; i=$((i+5))
  done
  warn "$pod não ficou Ready em ${to}s"; return 1
}

# ---------------------------------------------------------------------------
log "1) KAFKA (onap-strimzi)"
deploy_comp strimzi
# hostPath dirs sobem root:root; Kafka roda como UID 1001 -> AccessDenied.
for d in broker-0 controller-0; do
  p="/dockerdata-nfs/onap/strimzi-kafka/$d"
  if [ -d "$p" ]; then
    owner=$(stat -c '%u' "$p" 2>/dev/null || echo "?")
    if [ "$owner" != "1001" ]; then
      log "chown 1001 em $p (precisa de sudo)"
      sudo chown -R 1001:1001 "$p" || warn "chown falhou em $p"
      # reinicia os pods para reformatar
      $K -n $NS delete pod -l strimzi.io/cluster=onap-strimzi --ignore-not-found 2>/dev/null
    fi
  fi
done
wait_ready onap-strimzi-onap-strimzi-broker-0 300 || true

# ---------------------------------------------------------------------------
log "2) MARIADB GALERA (onap-mariadb-galera)"
if [ "$WIPE_STALE" = "1" ]; then
  warn "WIPE_STALE=1 -> removendo release + PVC órfão do Galera (DESTRUTIVO)"
  helm uninstall onap-mariadb-galera -n "$NS" 2>/dev/null || true
  $K -n $NS delete pvc storage-mariadb-galera-0 --ignore-not-found --wait=false 2>/dev/null || true
  sleep 8
fi
deploy_comp mariadb-galera
if ! wait_ready mariadb-galera-0 260; then
  warn "Galera não ficou Ready. Se for erro de credencial (PVC órfão de instância antiga),"
  warn "rode de novo com: WIPE_STALE=1 ./$(basename "$0")"
fi

# ---------------------------------------------------------------------------
log "3) POSTGRES (onap-postgres / pgset)"
deploy_comp postgres
wait_ready "$($K -n $NS get pod -l app.kubernetes.io/instance=onap-postgres -o name 2>/dev/null | grep primary | head -1 | cut -d/ -f2)" 200 || true

# Recria o usuário 'cps' no postgres novo (o job antigo já está Complete/imutável).
log "3b) Rerun do job cps-postgres-init (cria usuário cps + cpsdb)"
JOB=onap-cps-postgres-init-config-job
if $K -n $NS get job "$JOB" >/dev/null 2>&1; then
  tmp="$(mktemp /tmp/cps-pg-init.XXXXXX.yaml)"
  $K -n $NS get job "$JOB" -o yaml > "$tmp"
  python3 -I - "$tmp" <<'PY'
import sys,yaml
p=sys.argv[1]; d=yaml.safe_load(open(p)); d.pop('status',None)
m=d.setdefault('metadata',{})
for k in ('uid','resourceVersion','creationTimestamp','generation','managedFields','ownerReferences','annotations'): m.pop(k,None)
for store in (m, d.get('spec',{}).get('template',{}).get('metadata',{})):
    L=store.get('labels',{}) or {}
    for k in list(L):
        if any(x in k for x in ('controller-uid','batch.kubernetes.io','job-name')): L.pop(k,None)
    store['labels']=L
d['spec'].pop('selector',None)
yaml.safe_dump(d,open(p,'w'),default_flow_style=False)
PY
  $K -n $NS delete job "$JOB" --ignore-not-found 2>/dev/null
  $K -n $NS apply -f "$tmp" && rm -f "$tmp"
  echo "  aguardando o job concluir..."
  $K -n $NS wait --for=condition=complete job/"$JOB" --timeout=180s 2>/dev/null || warn "job não concluiu a tempo"
  # força o cps-core a reautenticar
  $K -n $NS delete pod -l app.kubernetes.io/name=cps-core --ignore-not-found 2>/dev/null || true
else
  warn "job $JOB não existe; pulei (cps-core pode precisar do usuário cps criado manualmente)"
fi

# ---------------------------------------------------------------------------
log "4) TEIV no smo: KafkaUser + KafkaTopic + cópia de secrets"
# Cria os KafkaUser/Topic no namespace onap (Strimzi gera os secrets *-ku lá).
$K apply -f - <<'YAML'
apiVersion: kafka.strimzi.io/v1beta2
kind: KafkaTopic
metadata: {name: topology-inventory-ingestion-kt, namespace: onap, labels: {strimzi.io/cluster: onap-strimzi}}
spec: {topicName: topology-inventory-ingestion, config: {retention.ms: 7200000, segment.bytes: 1073741824}}
---
apiVersion: kafka.strimzi.io/v1beta2
kind: KafkaUser
metadata: {name: focom-to-teiv-adapter-ku, namespace: onap, labels: {strimzi.io/cluster: onap-strimzi}}
spec:
  authentication: {type: scram-sha-512}
  authorization:
    type: simple
    acls: [{resource: {type: topic, patternType: literal, name: topology-inventory-ingestion}, operations: [Write]}]
---
apiVersion: kafka.strimzi.io/v1beta2
kind: KafkaUser
metadata: {name: ncmp-to-teiv-adapter-ku, namespace: onap, labels: {strimzi.io/cluster: onap-strimzi}}
spec:
  authentication: {type: scram-sha-512}
  authorization:
    type: simple
    acls: [{resource: {type: topic, patternType: literal, name: topology-inventory-ingestion}, operations: [Write]}]
---
apiVersion: kafka.strimzi.io/v1beta2
kind: KafkaUser
metadata: {name: topology-exposure-ku, namespace: onap, labels: {strimzi.io/cluster: onap-strimzi}}
spec:
  authentication: {type: scram-sha-512}
  authorization:
    type: simple
    acls:
      - {resource: {type: group, patternType: literal, name: topology-inventory-ingestion-consumer}, operations: [Read]}
      - {resource: {type: topic, patternType: literal, name: topology-inventory-ingestion}, operations: [Create, Read, Write]}
---
apiVersion: kafka.strimzi.io/v1beta2
kind: KafkaUser
metadata: {name: topology-ingestion-ku, namespace: onap, labels: {strimzi.io/cluster: onap-strimzi}}
spec:
  authentication: {type: scram-sha-512}
  authorization:
    type: simple
    acls:
      - {resource: {type: group, patternType: literal, name: topology-inventory-ingestion-consumer}, operations: [Read]}
      - {resource: {type: topic, patternType: literal, name: topology-inventory-ingestion}, operations: [Create, Read, Write]}
YAML

TEIV_USERS="topology-exposure-ku topology-ingestion-ku focom-to-teiv-adapter-ku ncmp-to-teiv-adapter-ku"
for s in $TEIV_USERS; do
  i=0; until $K -n $NS get secret "$s" >/dev/null 2>&1; do
    i=$((i+1)); [ $i -gt 30 ] && { warn "secret $s não apareceu no onap"; break; }
    echo "  aguardando Strimzi gerar o secret $s ... ($i/30)"; sleep 5
  done
done
for s in $TEIV_USERS; do
  $K -n $NS get secret "$s" -o json 2>/dev/null \
    | jq 'del(.metadata.namespace,.metadata.creationTimestamp,.metadata.resourceVersion,.metadata.uid,.metadata.ownerReferences)' \
    | $K -n smo apply -f - >/dev/null 2>&1 && echo "  copiado p/ smo: $s"
done
for d in topology-exposure topology-ingestion focom-to-teiv-adapter ncmp-to-teiv-adapter; do
  $K -n smo rollout restart deploy "$d" >/dev/null 2>&1 || true
done

# ---------------------------------------------------------------------------
log "5) MINIO (smo): repointar para imagem puxável"
# O MinIO removeu as imagens community dos registros públicos em 2025 (Docker Hub
# apagou minio/minio; quay ficou privado). A única puxável é a bitnamilegacy, que
# traz o MESMO binário upstream. No server usamos command:[minio] para os args do
# chart (server --console-address :9001 /data/0/) rodarem contra o binário (que
# está no PATH). Idempotente: só age se ainda não estiver na imagem alvo.
MINIO_IMG="${MINIO_IMG:-docker.io/bitnamilegacy/minio:latest}"
MC_IMG="${MC_IMG:-docker.io/bitnamilegacy/minio-client:latest}"
if $K -n smo get statefulset minio >/dev/null 2>&1; then
  atual="$($K -n smo get statefulset minio -o jsonpath='{.spec.template.spec.containers[?(@.name=="minio")].image}' 2>/dev/null || true)"
  if [ "$atual" != "$MINIO_IMG" ]; then
    $K -n smo patch statefulset minio --type=strategic \
      -p "{\"spec\":{\"template\":{\"spec\":{\"containers\":[{\"name\":\"minio\",\"image\":\"${MINIO_IMG}\",\"command\":[\"minio\"],\"imagePullPolicy\":\"IfNotPresent\"}]}}}}" >/dev/null 2>&1 \
      && $K -n smo delete pod minio-0 --ignore-not-found >/dev/null 2>&1 \
      && echo "  minio -> ${MINIO_IMG} (command: minio)"
  else
    echo "  minio já em ${MINIO_IMG}"
  fi
  # minio-client é um Pod avulso (sem controller): recria com a imagem nova se preciso.
  cli="$($K -n smo get pod minio-client -o jsonpath='{.spec.containers[0].image}' 2>/dev/null || true)"
  if [ -n "$cli" ] && [ "$cli" != "$MC_IMG" ]; then
    tmp="$(mktemp /tmp/minio-client.XXXXXX.yaml)"
    if $K -n smo get pod minio-client -o yaml > "$tmp" 2>/dev/null; then
      python3 -I - "$tmp" "$MC_IMG" <<'PY'
import sys,yaml
p,img=sys.argv[1],sys.argv[2]; d=yaml.safe_load(open(p)); d.pop('status',None)
m=d.get('metadata',{})
for k in ('uid','resourceVersion','creationTimestamp','generation','managedFields','ownerReferences'): m.pop(k,None)
sp=d['spec']; sp.pop('nodeName',None)
for c in sp.get('containers',[]):
    if 'minio' in c.get('image',''): c['image']=img; c['imagePullPolicy']='IfNotPresent'
yaml.safe_dump(d,open(p,'w'),default_flow_style=False)
PY
      $K -n smo delete pod minio-client --ignore-not-found >/dev/null 2>&1
      $K -n smo apply -f "$tmp" >/dev/null 2>&1 && echo "  minio-client -> ${MC_IMG}"
      rm -f "$tmp"
    fi
  elif [ "$cli" = "$MC_IMG" ]; then
    echo "  minio-client já em ${MC_IMG}"
  fi
else
  echo "  (StatefulSet minio não existe neste deploy; pulado)"
fi

# ---------------------------------------------------------------------------
if [ "$REACTIVATE" = "1" ]; then
  log "6) Reativando componentes ONAP escalados a 0"
  $K -n $NS scale deploy \
     onap-cps-core onap-policy-clamp-ac-a1pms-ppnt onap-policy-clamp-ac-http-ppnt \
     onap-policy-clamp-ac-k8s-ppnt onap-policy-clamp-ac-kserve-ppnt \
     onap-policy-clamp-ac-pf-ppnt onap-policy-clamp-runtime-acm \
     onap-sdnc-ansible-server onap-sdnc-web --replicas=1 2>/dev/null || true
  $K -n $NS scale statefulset onap-sdnc --replicas=1 2>/dev/null || true
fi

# ---------------------------------------------------------------------------
log "RESUMO"
echo "onap:"; $K -n $NS get pods --no-headers 2>/dev/null | awk '{print $3}' | sort | uniq -c
echo "smo TEIV:";  $K -n smo get pods 2>/dev/null | grep -iE "teiv|topology" || true
echo "smo minio:"; $K -n smo get pods 2>/dev/null | grep -iE "minio" || true
echo
echo "Observações:"
echo "  - minio foi repointado para bitnamilegacy (patch AO VIVO, não persistido no chart;"
echo "    um 'helm upgrade oran-smo' reverte). Console web: svc minio-web (NodePort 32293)."
echo "  - kubectl logs/exec: se quebrar com cert do kubelet p/ IP antigo, NÃO basta"
echo "    'microk8s refresh-certs -e server.crt' (não cobre kubelet.crt). É preciso"
echo "    regenerar o kubelet.crt com a CA atual e reiniciar o kubelite."
