# Instalação em detalhe

[← Voltar ao README](../README.md)

O que o script de instalação faz, como personalizá-lo e como remover tudo. Para instalar com as opções padrão, basta o [início rápido](../README.md#início-rápido).

## O que o script faz

| Etapa | Ação |
|---|---|
| **1. Dependências** | Instala `git`, `curl`, `wget`, `jq`, `make` e `snapd`. |
| **2. Código** | Clona o repositório oficial `it/dep` em `~/oran-sc/dep`, com o submódulo que traz os plugins do Helm. Se a pasta já existir, mantém a versão atual. Em seguida, pergunta o flavour. |
| **3. Kubernetes** | Instala MicroK8s e `kubectl`, se ainda não existirem, e ativa DNS e armazenamento local. |
| **4. Helm** | Instala o Helm 3, se necessário, além dos plugins e repositórios de charts. |
| **5. Deploy** | Instala o Non-RT RIC no namespace `nonrtric` e confere se a release foi criada. |

O acesso ao cluster fica em `~/.kube/microk8s-nonrtric.config`. Se você ainda não tiver um `~/.kube/config`, o script cria um link para esse arquivo. Se já tiver, o seu é preservado, e será preciso executar em cada novo terminal:

```bash
export KUBECONFIG=~/.kube/microk8s-nonrtric.config
```

### Opções

As opções são variáveis de ambiente:

| Variável | Padrão | Função |
|---|---|---|
| `WORK_DIR` | `~/oran-sc` | Pasta onde o código é baixado |
| `REPO_URL` | `https://gerrit.o-ran-sc.org/r/it/dep` | Repositório de origem |
| `BRANCH` | `n-release` | Versão do `it/dep` (ou `master`) |
| `FLAVOUR` | *(pergunta)* | Perfil de instalação. Se definido, o script não pergunta |
| `MODE` | `release` | Charts estáveis (`release`) ou em desenvolvimento (`snapshot`) |
| `K8S_CHANNEL` | `1.32/stable` | Versão do Kubernetes |
| `DNS_SERVER` | *(DNS da VM)* | IPv4 do servidor DNS usado pelos pods. Veja [quando usar](solucao-de-problemas.md#pods-não-resolvem-nomes-externos) |
| `REINSTALAR` | `nao` | Com `sim`, reaplica a instalação sem perguntar, se já houver uma |

Exemplo:

```bash
FLAVOUR=standalone-nonrtric MODE=snapshot ./scripts/install-nonrtric.sh
```

Sem um terminal interativo (em automações, por exemplo), o script usa `standalone-nonrtric`.

`BRANCH` só tem efeito no primeiro download, e `K8S_CHANNEL`, só quando MicroK8s ou `kubectl` ainda não estão instalados.

### Se já estiver instalado

Antes de alterar qualquer coisa, o script procura uma instalação anterior. Se encontrar, mostra as releases do Helm e os pods que não estão prontos e pergunta se deve reaplicar por cima. Enter mantém tudo como está. Sem terminal interativo, ele para sem alterar nada: o código de saída é `0` se tudo estiver pronto e `1` se a instalação estiver incompleta.

Para trocar de flavour, [remova](#remover) a instalação atual antes: reaplicar por cima pode deixar componentes do flavour anterior.

## Componentes instalados

Esta lista, a verificação a seguir e o guia de [acesso pela web](acesso-web.md) valem para o flavour `standalone-nonrtric`. Para os outros, veja [Flavours](flavours.md).

| Componente | Função |
|---|---|
| `controlpanel` | Painel web |
| `nonrtricgateway` | Encaminha as chamadas do painel para as APIs |
| `policymanagementservice` | Gerencia políticas A1 |
| `informationservice` | Coordena produtores e consumidores de dados |
| `dmaapadapterservice` | Entrega dados do DMaaP/Kafka aos consumidores |
| `rappmanager` | Gerencia o ciclo de vida de rApps |
| `servicemanager` e `capifcore` | Registro e descoberta de serviços (CAPIF) |
| `oran-nonrtric-kong` | API gateway |
| `oran-nonrtric-postgresql` | Banco de dados do Kong |
| `a1-sim-*` | Seis simuladores da interface A1 |

## Verificar a instalação

**1. Confira os pods.** A inicialização pode levar vários minutos:

```bash
kubectl get pods -n nonrtric -w
```

Todos devem chegar a `Running`, exceto `oran-nonrtric-kong-init-migrations`, que termina como `Completed`. Pressione `Ctrl+C` para sair.

**2. Confira a release do Helm.** O status deve ser `deployed`:

```bash
helm status oran-nonrtric -n nonrtric
```

**3. Teste a API de políticas:**

```bash
curl http://localhost:30094/a1-policy/v2/status
```

Resposta esperada:

```json
{"status":"success"}
```

## Remover

O comando abaixo apaga o Non-RT RIC **e todos os seus dados**:

```bash
helm uninstall oran-nonrtric -n nonrtric
kubectl delete namespace nonrtric
```

O MicroK8s, o Helm e os demais itens de apoio permanecem instalados.

Nos outros flavours, há componentes também em `onap`, `smo` e outros namespaces. Use o removedor oficial:

```bash
~/oran-sc/dep/smo-install/scripts/uninstall-all.sh
```

> **Atenção:** ele apaga **todos** os volumes persistentes do cluster, inclusive os de outras aplicações, e o conteúdo de `/dockerdata-nfs` e `/dockerdata`. Use-o apenas em um cluster dedicado a este laboratório.
