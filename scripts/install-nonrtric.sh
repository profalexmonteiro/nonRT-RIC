#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Instalação do Non-RT RIC (O-RAN Software Community) em MicroK8s
# Alvo: Ubuntu 22.04 LTS, x86_64
#
# Usa o fluxo atual do it/dep (smo-install) com os charts já publicados no Nexus.
# O flavour é escolhido em um menu, ou pela variável FLAVOUR. Rode com seu usuário normal, SEM sudo: o
# Helm guarda repositórios e plugins no HOME de quem executa.
# ==============================================================================

WORK_DIR="${WORK_DIR:-${HOME}/oran-sc}"
REPO_URL="${REPO_URL:-https://gerrit.o-ran-sc.org/r/it/dep}"
BRANCH="${BRANCH:-n-release}"                 # ou "master"
FLAVOUR="${FLAVOUR:-}"                        # vazio = pergunta durante a execução
DEFAULT_FLAVOUR="standalone-nonrtric"         # usado com Enter ou sem terminal
MODE="${MODE:-release}"                       # "release" ou "snapshot"
K8S_CHANNEL="${K8S_CHANNEL:-1.32/stable}"     # o README do it/dep pede 1.30+

step() { printf '\n=== %s\n' "$*"; }
die()  { printf 'ERRO: %s\n' "$*" >&2; exit 1; }

# O 2-install-oran.sh só aceita "default" ou pastas com os dois *-flavour-config.yaml.
flavour_valido() {
    [ "$1" = "default" ] && [ -d "${OVERRIDES}/default" ] && return 0
    [ -n "$1" ] && [ -f "${OVERRIDES}/$1/onap-flavour-config.yaml" ] \
        && [ -f "${OVERRIDES}/$1/oran-flavour-config.yaml" ]
}

descricao_flavour() {
    case "$1" in
        standalone-nonrtric) echo "só o Non-RT RIC, com simuladores A1 (mais leve)" ;;
        default)             echo "SMO completo: ONAP + Non-RT RIC (64 GB de RAM, 20 vCPUs)" ;;
        ranpm)               echo "gerência de desempenho da RAN (RANPM)" ;;
        ranpm-pynts-es-rapp) echo "SMO completo, preparado para o rApp de economia de energia" ;;
        rappmanager)         echo "gerência de rApps (rAppManager)" ;;
        *)                   echo "sem descrição" ;;
    esac
}

# Mostra o menu e grava a escolha em FLAVOUR.
escolher_flavour() {
    local dir nome i resposta opcoes=()
    for dir in "${OVERRIDES}"/*/; do
        nome="$(basename "${dir}")"
        if flavour_valido "${nome}"; then opcoes+=("${nome}"); fi
    done
    [ "${#opcoes[@]}" -gt 0 ] || die "nenhum flavour encontrado em ${OVERRIDES}."

    printf '\nQual flavour deseja instalar?\n'
    for i in "${!opcoes[@]}"; do
        printf '  %d) %-22s %s\n' "$((i + 1))" "${opcoes[i]}" "$(descricao_flavour "${opcoes[i]}")"
    done
    while true; do
        read -r -p "Número [Enter = ${DEFAULT_FLAVOUR}]: " resposta || die "nenhum flavour escolhido."
        if [ -z "${resposta}" ]; then
            FLAVOUR="${DEFAULT_FLAVOUR}"
            return
        fi
        if [[ "${resposta}" =~ ^[1-9][0-9]?$ ]] && [ "${resposta}" -le "${#opcoes[@]}" ]; then
            FLAVOUR="${opcoes[resposta - 1]}"
            return
        fi
        echo "Opção inválida; digite um número de 1 a ${#opcoes[@]}."
    done
}

[ "${EUID}" -ne 0 ] || die "rode com seu usuário normal, sem sudo."
[ "$(uname -m)" = "x86_64" ] || die "o script do Helm no it/dep baixa binários amd64."

step "[1/5] Dependências do sistema"
sudo apt-get update -y
sudo apt-get install -y git curl wget jq make snapd

step "[2/5] Código do it/dep (branch ${BRANCH})"
mkdir -p "${WORK_DIR}"
if [ ! -d "${WORK_DIR}/dep/.git" ]; then
    git clone -b "${BRANCH}" "${REPO_URL}" "${WORK_DIR}/dep"
else
    echo "Já existe; mantendo a versão atual: $(git -C "${WORK_DIR}/dep" rev-parse --abbrev-ref HEAD)"
fi
# Só este submódulo é necessário: traz os plugins "deploy" e "undeploy" do Helm.
git -C "${WORK_DIR}/dep" submodule update --init smo-install/onap_oom

SCRIPTS="${WORK_DIR}/dep/smo-install/scripts"
OVERRIDES="${WORK_DIR}/dep/smo-install/helm-override"
if [ -z "${FLAVOUR}" ]; then
    if [ -t 0 ]; then
        escolher_flavour
    else
        FLAVOUR="${DEFAULT_FLAVOUR}"
    fi
fi
flavour_valido "${FLAVOUR}" || die "flavour '${FLAVOUR}' não existe ou não é suportado na branch em uso."
echo "Flavour selecionado: ${FLAVOUR}"

step "[3/5] MicroK8s e kubectl (${K8S_CHANNEL})"
# Não usa o 0-setup-microk8s.sh: ele remove um MicroK8s existente e instala o 1.27.
if ! snap list microk8s >/dev/null 2>&1; then
    sudo snap install microk8s --classic --channel="${K8S_CHANNEL}"
fi
if ! command -v kubectl >/dev/null 2>&1; then
    sudo snap install kubectl --classic --channel="${K8S_CHANNEL}"
fi
sudo microk8s status --wait-ready --timeout 300
sudo microk8s enable dns
sudo microk8s enable hostpath-storage

# Mantém um arquivo próprio e usa ~/.kube/config apenas quando ainda não existe.
mkdir -p "${HOME}/.kube"
export KUBECONFIG="${HOME}/.kube/microk8s-nonrtric.config"
# shellcheck disable=SC2024  # o arquivo deve mesmo ser gravado como o usuário atual
( umask 077; sudo microk8s config > "${KUBECONFIG}" )
DEFAULT_KUBECONFIG="${HOME}/.kube/config"
if [ ! -e "${DEFAULT_KUBECONFIG}" ] && [ ! -L "${DEFAULT_KUBECONFIG}" ]; then
    ln -s "${KUBECONFIG}" "${DEFAULT_KUBECONFIG}"
fi
kubectl wait --for=condition=Ready node --all --timeout=300s

step "[4/5] Helm 3, plugins e repositórios"
bash "${SCRIPTS}/layer-0/0-setup-helm3.sh"
grep -qE '^deploy[[:space:]]' <<<"$(helm plugin list)" || die "o plugin 'deploy' do Helm não foi instalado."
grep -qE "^oran-${MODE}[[:space:]]" <<<"$(helm repo list)" || die "repositório Helm 'oran-${MODE}' ausente."

step "[5/5] Deploy (flavour ${FLAVOUR}, modo ${MODE})"
bash "${SCRIPTS}/layer-2/2-install-oran.sh" "${FLAVOUR}" "${MODE}"

# O instalador do it/dep não para quando um passo falha; confere aqui.
helm status oran-nonrtric -n nonrtric >/dev/null 2>&1 \
    || die "a release oran-nonrtric não foi criada; veja a saída acima."

kubectl get pods,svc -n nonrtric
if [ "$(readlink -f "${DEFAULT_KUBECONFIG}")" = "$(readlink -f "${KUBECONFIG}")" ]; then
    cat <<EOF

Deploy enviado. Os pods podem levar vários minutos para ficar prontos:
  kubectl get pods -n nonrtric -w
EOF
else
    cat <<EOF

Deploy enviado. Os pods podem levar vários minutos para ficar prontos:
  export KUBECONFIG=${KUBECONFIG}
  kubectl get pods -n nonrtric -w
EOF
fi
