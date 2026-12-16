#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Instalação do Non-RT RIC (O-RAN Software Community) em MicroK8s
# Alvo: Ubuntu 22.04 LTS, x86_64
#
# Usa o fluxo atual do it/dep (smo-install, flavour "standalone-nonrtric") com
# os charts já publicados no Nexus. Rode com seu usuário normal, SEM sudo: o
# Helm guarda repositórios e plugins no HOME de quem executa.
# ==============================================================================

WORK_DIR="${WORK_DIR:-${HOME}/oran-sc}"
REPO_URL="${REPO_URL:-https://gerrit.o-ran-sc.org/r/it/dep}"
BRANCH="${BRANCH:-n-release}"                 # ou "master"
FLAVOUR="${FLAVOUR:-standalone-nonrtric}"     # pasta em smo-install/helm-override/
MODE="${MODE:-release}"                       # "release" ou "snapshot"
K8S_CHANNEL="${K8S_CHANNEL:-1.32/stable}"     # o README do it/dep pede 1.30+

step() { printf '\n=== %s\n' "$*"; }
die()  { printf 'ERRO: %s\n' "$*" >&2; exit 1; }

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
[ -d "${WORK_DIR}/dep/smo-install/helm-override/${FLAVOUR}" ] \
    || die "flavour '${FLAVOUR}' não existe na branch em uso."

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

# Arquivo próprio, para não sobrescrever um ~/.kube/config existente.
mkdir -p "${HOME}/.kube"
export KUBECONFIG="${HOME}/.kube/microk8s-nonrtric.config"
# shellcheck disable=SC2024  # o arquivo deve mesmo ser gravado como o usuário atual
( umask 077; sudo microk8s config > "${KUBECONFIG}" )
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
cat <<EOF

Deploy enviado. Os pods podem levar vários minutos para ficar prontos:
  export KUBECONFIG=${KUBECONFIG}
  kubectl get pods -n nonrtric -w
EOF
