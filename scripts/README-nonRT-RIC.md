# Non-RT RIC em MicroK8s

Este repositório contém o [install-nonrtric.sh](install-nonrtric.sh), um script que instala o **Non-RT RIC** da O-RAN Software Community (O-RAN SC) em uma única máquina Ubuntu, usando MicroK8s.

É indicado para **laboratório, ensino e testes**. Não use em produção: os serviços ficam expostos sem autenticação.

## O que é o Non-RT RIC

Na arquitetura O-RAN, o **Non-RT RIC** (*Non-Real-Time RAN Intelligent Controller*) otimiza a rede de acesso em ciclos de controle acima de 1 segundo. Ele faz parte do SMO (*Service Management and Orchestration*) e envia políticas ao **Near-RT RIC** pela **interface A1**.

```text
   rApps / painel web
          │
   ┌──────▼──────┐    interface A1    ┌──────────────┐
   │ Non-RT RIC  │ ─────────────────► │ Near-RT RIC  │
   └─────────────┘     (políticas)    └──────────────┘
                                  aqui: simuladores A1
```

Nesta instalação não há um Near-RT RIC real. Seis **simuladores A1** ocupam o lugar dele.

## Requisitos

| Item | Necessário |
|---|---|
| Sistema | Ubuntu 22.04 LTS |
| Arquitetura | x86_64 |
| Usuário | Comum, com permissão de `sudo` (não execute como root) |
| Rede | Acesso à internet |

**Recursos de hardware:** o projeto `it/dep` recomenda 64 GB de RAM, 20 vCPUs e 100 GB de disco, mas para o SMO completo. O script instala só o Non-RT RIC, que já rodou em uma VM com 7 vCPUs e 8 GB de RAM.

## Instalação

```bash
git clone https://github.com/profalexmonteiro/nonRT-RIC.git
cd nonRT-RIC
./install-nonrtric.sh
```

Não coloque `sudo` na frente do comando. O script pede a senha quando precisa e se recusa a rodar como root, porque o Helm guarda suas configurações na pasta pessoal de quem o executa.

## O que o script faz

| Etapa | Ação |
|---|---|
| **1. Dependências** | Instala `git`, `curl`, `wget`, `jq`, `make` e `snapd`. |
| **2. Código** | Clona o repositório oficial `it/dep` em `~/oran-sc/dep`, com o submódulo que traz os plugins do Helm. Se a pasta já existir, mantém a versão atual. |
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
| `FLAVOUR` | `standalone-nonrtric` | Perfil de instalação |
| `MODE` | `release` | Charts estáveis (`release`) ou em desenvolvimento (`snapshot`) |
| `K8S_CHANNEL` | `1.32/stable` | Versão do Kubernetes |

Exemplo:

```bash
MODE=snapshot BRANCH=master ./install-nonrtric.sh
```

`BRANCH` só tem efeito no primeiro download, e `K8S_CHANNEL`, só quando MicroK8s ou `kubectl` ainda não estão instalados.

## Componentes instalados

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

## Acessar pela web

### 1. Descubra o IP da máquina

```bash
hostname -I
```

Use o primeiro endereço da lista no lugar de `IP_DA_MAQUINA`.

### 2. Abra o painel

```text
http://IP_DA_MAQUINA:30091
```

Use `http://`, não `https://`. **O painel não pede login.**

### 3. Se o painel não abrir de outro computador

Isso é comum em VMs com rede NAT (no VirtualBox, o IP costuma ser `10.0.2.15`), pois esse endereço não é acessível de fora da VM.

**Opção A: redirecionar a porta no VirtualBox.** Em *Configurações → Rede → Avançado → Redirecionamento de Portas*, crie uma regra TCP com porta 30091 no hospedeiro e 30091 no convidado.

**Opção B: criar um túnel SSH.** No seu computador, execute:

```bash
ssh -L 30091:localhost:30091 USUARIO@ENDERECO_SSH
```

`ENDERECO_SSH` é o mesmo que você já usa para conectar à máquina. Se a porta SSH não for a 22, acrescente `-p PORTA`.

Nas duas opções, abra `http://localhost:30091` no seu computador.

### Portas

| Porta | Serviço | Uso |
|---|---|---|
| **30091** | **Painel web (HTTP)** | **Abrir no navegador** |
| 30092 | Painel web (HTTPS) | Não funciona na configuração padrão |
| 30093 | Non-RT RIC Gateway | API |
| 30094 | Policy Management (HTTP) | API |
| 30095 | Policy Management (HTTPS) | API, com certificado autoassinado |
| 32080 | Kong Proxy | Entrada das APIs pelo gateway |
| 32081 | Kong Admin | API de administração do Kong |
| *variável* | Kong Manager | Interface web do Kong |
| *variável* | Service Manager | API |

As portas variáveis são sorteadas pelo Kubernetes a cada instalação. Para consultá-las:

```bash
kubectl get svc -n nonrtric
```

Na coluna `PORT(S)`, o formato é `porta_interna:porta_externa`. Em `8002:32560/TCP`, por exemplo, acesse a 32560.

### Kong Manager (opcional)

A interface do Kong busca os dados na porta 8001 do mesmo endereço, que não é exposta. Por isso, aberta diretamente, ela carrega sem dados. Use um túnel SSH para as duas portas, trocando `PORTA_MANAGER` pela porta externa correspondente à 8002:

```bash
ssh -L 8001:localhost:32081 -L 8002:localhost:PORTA_MANAGER USUARIO@ENDERECO_SSH
```

Depois, abra `http://localhost:8002`.

### Login e senha padrão

| Serviço | Usuário | Senha |
|---|---|---|
| Painel web | não há | não há |
| APIs (portas 30093 a 30095 e 32080) | não há | não há |
| Kong Admin e Kong Manager | não há | não há |
| PostgreSQL (interno) | `kong` | `kong` |

O PostgreSQL só é acessível dentro do cluster; você não precisa dessa senha para usar o painel.

> **Atenção:** qualquer pessoa com acesso à rede da máquina pode usar o painel e administrar o Kong. Mantenha a máquina em uma rede privada ou restrinja as portas no firewall.

## Solução de problemas

| Problema | O que fazer |
|---|---|
| `rode com seu usuário normal, sem sudo` | Execute sem `sudo` e fora da conta root. |
| `kubectl` não conecta ao cluster | Execute o `export KUBECONFIG=...` mostrado acima e confira com `sudo microk8s status`. |
| Pod em `Pending`, `ImagePullBackOff` ou `CrashLoopBackOff` | Veja os eventos: `kubectl describe pod NOME_DO_POD -n nonrtric` |
| Erro dentro de um serviço | Veja os logs: `kubectl logs NOME_DO_POD -n nonrtric` |
| Painel abre, mas não lista nenhum RIC | Veja a limitação abaixo. |

### Limitação conhecida: lista de RICs vazia

Na versão testada, os simuladores A1 rodam, mas não aparecem no painel, e esta consulta retorna `{"rics":[]}`:

```bash
curl http://localhost:30094/a1-policy/v2/rics
```

O motivo é uma divergência de caminhos no chart. O arquivo `application_configuration.json`, que lista os simuladores, é copiado para `/var/policy-management-service`, mas o serviço o procura em `/opt/app/policy-agent/data`. A instalação em si está correta.

## Remover

O comando abaixo apaga o Non-RT RIC **e todos os seus dados**:

```bash
helm uninstall oran-nonrtric -n nonrtric
kubectl delete namespace nonrtric
```

O MicroK8s, o Helm e os demais itens de apoio permanecem instalados.

## Referências

- [O-RAN Software Community](https://o-ran-sc.org)
- [Documentação do Non-RT RIC](https://docs.o-ran-sc.org/projects/o-ran-sc-nonrtric/en/latest/)
- [Código do it/dep](https://gerrit.o-ran-sc.org/r/it/dep)
- [MicroK8s](https://microk8s.io/docs)
