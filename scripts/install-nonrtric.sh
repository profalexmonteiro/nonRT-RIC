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
DNS_SERVER="${DNS_SERVER:-}"                  # IPv4 do DNS usado pelos pods; vazio = o da VM
REINSTALAR="${REINSTALAR:-nao}"               # "sim" = reaplica sem perguntar se já estiver instalado

step() { printf '\n=== %s\n' "$*"; }
die()  { printf 'ERRO: %s\n' "$*" >&2; exit 1; }
aviso() { printf 'AVISO: %s\n' "$*" >&2; }

ipv4_valido() {
    local octeto='(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])'
    [[ "$1" =~ ^${octeto}(\.${octeto}){3}$ ]]
}

# Só avisa: não impede a instalação. Os 15 GB livres são uma estimativa;
# 20 vCPUs e 100 GB são a recomendação do it/dep para o SMO completo.
conferir_recursos() {
    local total livre cpus
    read -r total livre < <(df -BG --output=size,avail /var | tail -n 1 | tr -d 'G')
    cpus="$(nproc)"
    if [ "${livre}" -lt 15 ]; then
        aviso "só ${livre} GB livres em /var; se o disco encher, o Kubernetes remove os pods."
    fi
    case "$1" in
        default|ranpm-pynts-es-rapp)
            # 95 e não 100: parte do disco fica com /boot e o sistema de arquivos.
            [ "${total}" -ge 95 ] || aviso "o SMO completo pede 100 GB de disco; /var tem ${total} GB."
            [ "${cpus}" -ge 20 ] || aviso "o SMO completo pede 20 vCPUs; esta VM tem ${cpus}."
            ;;
    esac
}

# Procura uma instalação anterior. Sem ela, ou se o cluster ainda não responde,
# retorna e o script segue. Se achar, mostra o estado e só continua com confirmação.
INSTALACAO_CONFERIDA=nao
conferir_instalacao() {
    local cmd releases pods com_erro nao_prontos completa=sim resposta
    [ "${INSTALACAO_CONFERIDA}" = "nao" ] || return 0
    for cmd in snap kubectl helm jq; do
        command -v "${cmd}" >/dev/null 2>&1 || return 0
    done
    snap list microk8s >/dev/null 2>&1 && [ -r "${KUBECONFIG}" ] || return 0
    kubectl get --raw /readyz --request-timeout=5s >/dev/null 2>&1 || return 0
    releases="$(helm list -A -a -o json)" || die "não foi possível listar as releases do Helm."
    pods="$(kubectl get pods -A -o json)" || die "não foi possível listar os pods."
    INSTALACAO_CONFERIDA=sim

    releases="$(jq -r '.[] | select(.namespace | IN("nonrtric", "onap", "smo"))
        | "\(.namespace)/\(.name) \(.status)"' <<<"${releases}")"
    [ -n "${releases}" ] || return 0
    com_erro="$(grep -v ' deployed$' <<<"${releases}" || true)"
    # Ignora pods encerrados: jobs concluídos e restos já substituídos por outros.
    nao_prontos="$(jq -r '.items[]
        | select(.metadata.namespace | IN("nonrtric", "onap", "smo"))
        | select(.status.phase | IN("Succeeded", "Failed") | not)
        | select(any(.status.conditions[]?; .type == "Ready" and .status == "True") | not)
        | "\(.metadata.namespace)/\(.metadata.name)"' <<<"${pods}")"

    step "Instalação existente encontrada"
    sed 's/^/  /' <<<"${releases}"
    if ! grep -q '^nonrtric/oran-nonrtric ' <<<"${releases}"; then
        completa=nao
        echo "Falta a release oran-nonrtric."
    fi
    if [ -n "${com_erro}" ]; then
        completa=nao
        printf 'Releases com problema:\n%s\n' "$(sed 's/^/  /' <<<"${com_erro}")"
    fi
    if [ -n "${nao_prontos}" ]; then
        completa=nao
        printf 'Pods que ainda não estão prontos:\n%s\n' "$(sed 's/^/  /' <<<"${nao_prontos}")"
    fi
    if [ "${completa}" = "sim" ]; then
        echo "O Non-RT RIC já está instalado e com todos os pods prontos."
    else
        echo "A instalação está incompleta ou ainda iniciando."
    fi

    [ "${REINSTALAR}" != "sim" ] || return 0
    if [ -t 0 ]; then
        read -r -p "Reaplicar a instalação por cima? [s/N]: " resposta || resposta=""
        case "${resposta}" in
            s|S|sim|Sim|SIM) return 0 ;;
        esac
    fi
    echo "Nada foi alterado. Para reaplicar sem perguntas, use REINSTALAR=sim."
    [ "${completa}" = "sim" ] && exit 0
    exit 1
}

# Troca o destino do "forward" no CoreDNS, para os nomes de fora do cluster.
configurar_dns() {
    local atual novo
    atual="$(kubectl get configmap coredns -n kube-system -o json)"
    novo="$(jq --arg dns "$1" \
        '.data.Corefile |= sub("forward \\. [^\\n{]*[^\\n{ ]"; "forward . " + $dns)' <<<"${atual}")"
    jq -e --arg dns "$1" '.data.Corefile | contains("forward . " + $dns)' <<<"${novo}" >/dev/null \
        || die "não foi possível ajustar o DNS: linha 'forward' ausente no CoreDNS."
    kubectl apply -f - <<<"${novo}"
    kubectl rollout restart deployment/coredns -n kube-system
    kubectl rollout status deployment/coredns -n kube-system --timeout=120s
}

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
        read -r -p "Número [Enter = ${DEFAULT_FLAVOUR}]: " resposta < /dev/tty || die "nenhum flavour escolhido."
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
[ -z "${DNS_SERVER}" ] || ipv4_valido "${DNS_SERVER}" || die "DNS_SERVER deve ser um único endereço IPv4."

export KUBECONFIG="${HOME}/.kube/microk8s-nonrtric.config"
conferir_instalacao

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
    if [ -r /dev/tty ]; then
        escolher_flavour
    else
        FLAVOUR="${DEFAULT_FLAVOUR}"
        echo "Sem terminal interativo; usando flavour padrão: ${DEFAULT_FLAVOUR}."
        echo "Para escolher, rode com um terminal ou defina FLAVOUR=<nome>."
    fi
fi
flavour_valido "${FLAVOUR}" || die "flavour '${FLAVOUR}' não existe ou não é suportado na branch em uso."
echo "Flavour selecionado: ${FLAVOUR}"
conferir_recursos "${FLAVOUR}"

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
# shellcheck disable=SC2024  # o arquivo deve mesmo ser gravado como o usuário atual
( umask 077; sudo microk8s config > "${KUBECONFIG}" )
DEFAULT_KUBECONFIG="${HOME}/.kube/config"
if [ ! -e "${DEFAULT_KUBECONFIG}" ] && [ ! -L "${DEFAULT_KUBECONFIG}" ]; then
    ln -s "${KUBECONFIG}" "${DEFAULT_KUBECONFIG}"
fi
kubectl wait --for=condition=Ready node --all --timeout=300s
if [ -n "${DNS_SERVER}" ]; then
    echo "Configurando o DNS dos pods: ${DNS_SERVER}"
    configurar_dns "${DNS_SERVER}"
fi

step "[4/5] Helm 3, plugins e repositórios"
bash "${SCRIPTS}/layer-0/0-setup-helm3.sh"
grep -qE '^deploy[[:space:]]' <<<"$(helm plugin list)" || die "o plugin 'deploy' do Helm não foi instalado."
grep -qE "^oran-${MODE}[[:space:]]" <<<"$(helm repo list)" || die "repositório Helm 'oran-${MODE}' ausente."

# Repete a conferência se o cluster estava parado no início.
conferir_instalacao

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

# ==============================================================================
# Pós-instalação: o fluxo do it/dep não para quando a CAMADA DE DADOS do ONAP
# (Kafka / MariaDB Galera / Postgres pgset) não sobe — e sem ela o ONAP entra em
# CrashLoop e o TEIV (namespace smo) fica em CreateContainerConfigError.
# Aqui só DETECTAMOS e APONTAMOS o reparo; não instalamos nada (install != repair).
# Pulado quando não há ONAP (ex.: flavour standalone-nonrtric).
# ==============================================================================
FIX_SCRIPT="${FIX_SCRIPT:-${HOME}/fix-onap-datalayer.sh}"
if kubectl get ns onap >/dev/null 2>&1; then
    faltando=()
    kubectl -n onap get kafka onap-strimzi   >/dev/null 2>&1 || faltando+=("Kafka onap-strimzi")
    kubectl -n onap get sts   mariadb-galera  >/dev/null 2>&1 || faltando+=("MariaDB Galera")
    kubectl -n onap get svc   tcp-pgset-primary >/dev/null 2>&1 || faltando+=("Postgres (pgset)")
    if [ "${#faltando[@]}" -gt 0 ]; then
        step "AVISO: camada de dados do ONAP incompleta"
        printf '  Ausente: %s\n' "${faltando[*]}"
        printf '  Isso causa CrashLoop no ONAP e CreateContainerConfigError no TEIV (namespace smo).\n'
        if [ -x "${FIX_SCRIPT}" ]; then
            printf '  Para corrigir, rode:  %s\n' "${FIX_SCRIPT}"
        else
            printf '  Script de reparo esperado em %s (defina FIX_SCRIPT=<caminho> se estiver em outro lugar).\n' "${FIX_SCRIPT}"
        fi
    fi
fi
