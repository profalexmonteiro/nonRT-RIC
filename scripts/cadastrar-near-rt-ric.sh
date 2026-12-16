#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Cadastra um Near-RT RIC no Non-RT RIC, mantendo os que já estão cadastrados.
#
# Rode na VM do Non-RT RIC:
#   ./scripts/cadastrar-near-rt-ric.sh IP_OU_URL [NOME] [ELEMENTO_DE_REDE ...]
#
# Exemplos:
#   ./scripts/cadastrar-near-rt-ric.sh 192.168.56.10
#   ./scripts/cadastrar-near-rt-ric.sh 192.168.56.10 blueprint-v1 gnb_1 gnb_2
#   ./scripts/cadastrar-near-rt-ric.sh http://192.168.56.10:32080/a1mediator blueprint-v1
#
# SIM=1 dispensa a confirmação quando há políticas que podem ser apagadas.
# ==============================================================================

PMS_URL="${PMS_URL:-http://localhost:30094}"
ARQUIVO="${ARQUIVO:-near-rt-ric.json}"
ESPERA="${ESPERA:-180}"     # segundos aguardando o estado AVAILABLE
API="${PMS_URL}/a1-policy/v2"

step() { printf '\n=== %s\n' "$*"; }
die()  { printf 'ERRO: %s\n' "$*" >&2; exit 1; }

[ "$#" -ge 1 ] || die "uso: $0 IP_OU_URL [NOME] [ELEMENTO_DE_REDE ...]"
case "$1" in
    http://*|https://*) BASE="${1%/}" ;;
    *)                  BASE="http://$1:32080/a1mediator" ;;
esac
NOME="${2:-near-rt-ric-1}"
shift "$(( $# > 2 ? 2 : $# ))"
[ "$#" -gt 0 ] || set -- gnb_1

command -v jq >/dev/null || die "jq não encontrado (sudo apt-get install jq)."
TMP="$(mktemp)"
trap 'rm -f "${TMP}"' EXIT

step "[1/4] Testando o Non-RT RIC e o Near-RT RIC"
curl -fsS -m 10 "${API}/status" >/dev/null || die "o serviço de políticas não respondeu em ${API}."
PREFIXO=""
for p in /A1-P/v2 /a1-p; do
    if TIPOS="$(curl -fsS -m 10 "${BASE}${p}/policytypes" 2>/dev/null)" \
        && jq -e 'type == "array"' >/dev/null 2>&1 <<<"${TIPOS}"; then
        PREFIXO="${p}"
        break
    fi
done
[ -n "${PREFIXO}" ] || die "nenhuma API A1 respondeu em ${BASE}. Confira IP, porta, firewall e a rede entre as VMs."
echo "API A1: ${BASE}${PREFIXO}"
echo "Tipos de política: $(jq -c . <<<"${TIPOS}")"

step "[2/4] Verificando compatibilidade e políticas existentes"
TOTAL=0
for tipo in $(jq -r '.[]' <<<"${TIPOS}"); do
    if [ "${PREFIXO}" = "/A1-P/v2" ]; then
        DEF="$(curl -fsS -m 10 "${BASE}${PREFIXO}/policytypes/${tipo}")" || die "não foi possível ler o tipo ${tipo}."
        jq -e 'has("policySchema")' >/dev/null <<<"${DEF}" \
            || die "o tipo ${tipo} usa um formato que o Non-RT RIC não lê. Rode antes o ajustar-a1-blueprint-v1.sh na VM do Near-RT RIC."
    fi
    LISTA="$(curl -fsS -m 10 "${BASE}${PREFIXO}/policytypes/${tipo}/policies")" \
        || die "não foi possível listar as políticas do tipo ${tipo}."
    TOTAL=$(( TOTAL + $(jq 'length' <<<"${LISTA}") ))
done
echo "Políticas existentes no Near-RT RIC: ${TOTAL}"
if [ "${TOTAL}" -gt 0 ] && [ "${SIM:-0}" != "1" ]; then
    echo "ATENÇÃO: o Non-RT RIC apaga do Near-RT RIC as políticas que ele não conhece."
    [ -t 0 ] || die "há políticas em risco; use SIM=1 para continuar sem confirmação."
    read -r -p "Continuar mesmo assim? [s/N] " r || r=""
    [[ "${r}" =~ ^[sS]$ ]] || die "cancelado; nada foi alterado."
fi

step "[3/4] Cadastrando ${NOME}"
# 404 = ainda não há configuração. Qualquer outra falha interrompe, para não
# sobrescrever cadastros existentes.
CODIGO="$(curl -sS -m 10 -o "${TMP}" -w '%{http_code}' "${API}/configuration")" || die "falha ao ler a configuração atual."
case "${CODIGO}" in
    200) jq -e '.config | type == "object"' "${TMP}" >/dev/null || die "configuração atual em formato inesperado." ;;
    404) echo '{"config":{"ric":[]}}' > "${TMP}" ;;
    *)   die "falha ao ler a configuração atual (HTTP ${CODIGO})." ;;
esac
NOVA="$(jq --arg nome "${NOME}" --arg url "${BASE}" \
    '.config.ric = ([.config.ric[]? | select(.name != $nome)]
        + [{name: $nome, baseUrl: $url, managedElementIds: $ARGS.positional}])' \
    "${TMP}" --args "$@")"
printf '%s\n' "${NOVA}" > "${ARQUIVO}"
CODIGO="$(curl -sS -m 10 -o "${TMP}" -w '%{http_code}' -X PUT "${API}/configuration" \
    -H 'Content-Type: application/json' -d @"${ARQUIVO}")" || die "falha ao enviar o cadastro."
[ "${CODIGO}" = "200" ] || die "cadastro recusado (HTTP ${CODIGO}): $(cat "${TMP}")"
echo "Cadastro enviado. Cópia salva em ${ARQUIVO}."

step "[4/4] Aguardando a conexão (até ${ESPERA}s)"
FIM=$(( SECONDS + ESPERA ))
ESTADO=""
while [ "${SECONDS}" -lt "${FIM}" ]; do
    ESTADO="$(curl -fsS -m 10 "${API}/rics" 2>/dev/null \
        | jq -r --arg nome "${NOME}" '.rics[]? | select(.ric_id == $nome) | .state' || true)"
    if [ "${ESTADO}" = "AVAILABLE" ]; then
        echo "${NOME} está AVAILABLE: conectado."
        echo "Se o pod do serviço de políticas for recriado, rode este script de novo."
        exit 0
    fi
    sleep 5
done
die "o RIC não ficou disponível (estado: ${ESTADO:-não listado}). Veja: kubectl logs -n nonrtric policymanagementservice-0 --tail=50"
