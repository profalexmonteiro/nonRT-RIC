#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Troca o A1 Mediator do Near-RT RIC (release I) pela versão 3.1.2 (release H),
# para que o Non-RT RIC consiga ler os tipos de política.
#
# Rode DENTRO da VM da Blueprint v1 do OpenRAN@Brasil, sem sudo.
#   ./ajustar-a1-blueprint-v1.sh            aplica a 3.1.2
#   ./ajustar-a1-blueprint-v1.sh desfazer   volta para a 3.2.2
# ==============================================================================

NS="${NS:-ricplt}"
DEPLOY="${DEPLOY:-deployment-ricplt-a1mediator}"
CONTAINER="${CONTAINER:-container-ricplt-a1mediator}"
IMAGEM="nexus3.o-ran-sc.org:10002/o-ran-sc/ric-plt-a1"
KONG_URL="${KONG_URL:-http://localhost:32080/a1mediator}"
TEMPO="${TEMPO:-300s}"

step() { printf '\n=== %s\n' "$*"; }
die()  { printf 'ERRO: %s\n' "$*" >&2; exit 1; }

imagem_atual() {
    kubectl get deployment "${DEPLOY}" -n "${NS}" \
        -o jsonpath="{.spec.template.spec.containers[?(@.name=='${CONTAINER}')].image}"
}

# O caminho da verificação de saúde muda junto com a versão.
aplicar() {  # $1 = imagem, $2 = prefixo da API
    kubectl patch deployment "${DEPLOY}" -n "${NS}" -p "
spec:
  template:
    spec:
      containers:
      - name: ${CONTAINER}
        image: $1
        livenessProbe:
          httpGet:
            path: $2/healthcheck
        readinessProbe:
          httpGet:
            path: $2/healthcheck
" && kubectl rollout status "deployment/${DEPLOY}" -n "${NS}" --timeout="${TEMPO}"
}

case "${1:-aplicar}" in
    aplicar)  NOVA="${IMAGEM}:3.1.2"; PREFIXO="/a1-p" ;;
    desfazer) NOVA="${IMAGEM}:3.2.2"; PREFIXO="/A1-P/v2" ;;
    *)        die "uso: $0 [aplicar|desfazer]" ;;
esac

step "[1/3] Verificando o A1 Mediator"
command -v kubectl >/dev/null || die "kubectl não encontrado. Rode dentro da VM da blueprint."
command -v curl >/dev/null || die "curl não encontrado."
ANTES="$(imagem_atual)" || die "deployment ${DEPLOY} não encontrado no namespace ${NS}."
[ -n "${ANTES}" ] || die "contêiner ${CONTAINER} não encontrado em ${DEPLOY}."
echo "Imagem atual: ${ANTES}"

step "[2/3] Aplicando ${NOVA##*:}"
if [ "${ANTES}" = "${NOVA}" ]; then
    echo "Já está na versão desejada; nada a trocar."
else
    case "${ANTES##*:}" in
        3.2.*) PREFIXO_ANTES="/A1-P/v2" ;;
        3.1.*) PREFIXO_ANTES="/a1-p" ;;
        *)     die "versão ${ANTES##*:} não prevista por este script; nada foi alterado." ;;
    esac
    if ! aplicar "${NOVA}" "${PREFIXO}"; then
        echo "A nova versão não ficou pronta. Voltando para ${ANTES}..." >&2
        aplicar "${ANTES}" "${PREFIXO_ANTES}" || die "a volta também falhou; veja: kubectl get pods -n ${NS}"
        die "troca cancelada; a versão anterior foi restaurada."
    fi
fi

step "[3/3] Testando a interface A1"
for _ in $(seq 1 12); do
    if RESPOSTA="$(curl -fsS -m 5 "${KONG_URL}${PREFIXO}/policytypes" 2>/dev/null)"; then
        echo "Tipos de política registrados: ${RESPOSTA}"
        printf '\nPronto. IPs desta VM: %s\n' "$(hostname -I)"
        if [ "${PREFIXO}" = "/a1-p" ]; then
            echo "Na VM do Non-RT RIC, execute (com um IP que ela alcance):"
            echo "  ./scripts/cadastrar-near-rt-ric.sh IP_DESTA_VM"
        fi
        exit 0
    fi
    sleep 5
done
die "a versão foi trocada, mas ${KONG_URL}${PREFIXO}/policytypes não respondeu."
