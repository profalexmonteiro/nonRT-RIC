# Flavours em detalhe

[← Voltar ao README](../README.md)

Um **flavour** é um conjunto de ajustes que liga ou desliga componentes. O instalador parte da configuração `default` e aplica por cima as mudanças do flavour escolhido. As descrições abaixo valem para a branch `n-release`.

## Qual escolher?

| Seu objetivo | Flavour |
|---|---|
| Aprender o básico, usar o painel e conhecer a interface A1 | `standalone-nonrtric` |
| Criar, instalar e gerenciar rApps | `rappmanager` |
| Coletar e analisar medições de desempenho da rede | `ranpm` |
| Rodar a demonstração do rApp de economia de energia | `ranpm-pynts-es-rapp` |
| Ter todos os blocos do SMO juntos | `default` |

## Comparação

**Non-RT RIC** (namespace `nonrtric`):

| Componente | `standalone-nonrtric` | `rappmanager` | `ranpm` | `ranpm-pynts-es-rapp` | `default` |
|---|:---:|:---:|:---:|:---:|:---:|
| Painel web, gateway e Kong | ✅ | ✅ | ✅ | ✅ | ✅ |
| Information Service | ✅ | ✅ | ✅ | ✅ | ✅ |
| Policy Management (A1) | ✅ | ✅ | ❌ | ✅ | ✅ |
| Simuladores A1 | ✅ | ❌ | ❌ | ✅ | ✅ |
| DMaaP Adapter | ✅ | ❌ | ❌ | ✅ | ✅ |
| rAppManager | ✅ | ✅ | ❌ | ✅ | ✅ |
| Service Manager e CAPIF | ✅ | ✅ | ❌ | ✅ | ✅ |
| DME Participant | ❌ | ✅ | ❌ | ✅ | ✅ |
| Topology | ❌ | ❌ | ❌ | ✅ | ✅ |

**ONAP** (namespace `onap`, exceto o operador Strimzi, em `strimzi-system`):

| Componente | `standalone-nonrtric` | `rappmanager` | `ranpm` | `ranpm-pynts-es-rapp` | `default` |
|---|:---:|:---:|:---:|:---:|:---:|
| Kafka (Strimzi) | ❌ | ✅ | ✅ | ✅ | ✅ |
| Policy Framework (inclui ACM) | ❌ | ✅ | ❌ | ✅ (reduzido) | ✅ |
| PostgreSQL | ❌ | ✅ | ❌ | ✅ | ✅ |
| SDNC e MariaDB | ❌ | ❌ | ✅ | ✅ | ✅ |
| VES Collector (DCAE) | ❌ | ❌ | ✅ | ✅ | ✅ |
| CPS/NCMP | ❌ | ❌ | ❌ | ✅ | ✅ |

**SMO** (namespace `smo`):

| Componente | `standalone-nonrtric` | `rappmanager` | `ranpm` | `ranpm-pynts-es-rapp` | `default` |
|---|:---:|:---:|:---:|:---:|:---:|
| RANPM | ❌ | ❌ | ✅ | ✅ | ✅ |
| Apoio: InfluxDB, MinIO, Keycloak, OPA e Redpanda Console | ❌ | ❌ | ✅ | ✅ | ✅ |
| TEIV (inventário de topologia) | ❌ | ❌ | ❌ | ✅ | ✅ |

## `standalone-nonrtric` (recomendado)

**Para que serve:** conhecer o Non-RT RIC sozinho, sem o restante do SMO. É o perfil mais leve.

**O que traz:** painel web, gerência de políticas A1, seis simuladores A1, Information Service, rAppManager, Service Manager e Kong.

**Limitações:**
- O rAppManager é instalado, mas sem o ACM do ONAP, que ele usa para implantar os charts dos rApps. Para implantar rApps, use `rappmanager`.
- O DMaaP Adapter é instalado, mas não há Kafka no cluster para fornecer dados.

## `rappmanager`

**Para que serve:** gerenciar o ciclo de vida de **rApps**, as aplicações que rodam sobre o Non-RT RIC.

**Como funciona:** o rAppManager recebe o pacote do rApp e aciona o **ACM** (*Automation Composition Management*, parte do Policy Framework do ONAP), que implanta no Kubernetes os charts contidos no pacote.

**Pontos de atenção:**
- O ACM só aceita charts de repositórios Helm autorizados. Por padrão, são Kong e Bitnami. Para usar outro, inclua-o em `repoList`, no arquivo `onap-flavour-config.yaml` do flavour.
- rApps baseados em KServe exigem a instalação do KServe à parte.
- Não há simuladores A1. O serviço de políticas é instalado, mas sem um Near-RT RIC para controlar.

## `ranpm`

**Para que serve:** coletar e processar **medições de desempenho** (PM, *Performance Management*) da rede de acesso.

**Como funciona:**

```text
Elemento de rede ─► VES Collector ─► Kafka ─► coletor de arquivos (DFC)
  (avisa que há                                        │
   um arquivo PM)                                      ▼
                    InfluxDB / consumidores ◄─ conversão de XML para JSON
```

1. O elemento de rede avisa o VES Collector de que há um novo arquivo de medições.
2. O coletor de arquivos (DFC) baixa esse arquivo.
3. O conteúdo é convertido de XML para JSON.
4. Os dados vão para o InfluxDB ou para outros consumidores, via Kafka.

**Pontos de atenção:**
- Não há gerência de políticas A1. As portas 30094 e 30095 não existem, e a parte de políticas do painel não funciona.
- Também não há rAppManager nem Service Manager.
- Para ver dados, é preciso ter elementos de rede, reais ou simulados, enviando medições.

## `ranpm-pynts-es-rapp`

**Para que serve:** preparar o ambiente da demonstração de **economia de energia** (*Energy Saving*, ES), em que um rApp analisa medições da rede para decidir quando poupar energia. O PYNTS é o simulador de O-DU usado na demonstração.

**O que traz:** praticamente os mesmos blocos do `default`, com um Policy Framework reduzido e o RANPM ajustado ao formato de medições TS 28.532.

**Pontos de atenção:**
- **O rApp e o simulador não são instalados automaticamente.** Para instalar o simulador, após o fim da instalação principal:

  ```bash
  ~/oran-sc/dep/smo-install/scripts/layer-2/2-install-simulators.sh ranpm-pynts-es-rapp
  ```

  Para o rApp, siga o [guia oficial do ES rApp](https://github.com/o-ran-sc/nonrtric-plt-rappmanager/blob/master/sample-rapp-generator/es-demo-rapp/README.md).
- A configuração traz um repositório Helm com IP fixo (`http://10.101.3.89:18080`), do ambiente dos autores. Troque-o pelo endereço do seu em `onap-flavour-config.yaml`.
- Usa imagens de desenvolvimento (`SNAPSHOT`) do CPS, que podem deixar de estar disponíveis.

## `default`

**Para que serve:** ter o **SMO completo**, com todos os blocos integrados. É a base dos demais flavours.

**O que traz:** todos os componentes das tabelas acima: Non-RT RIC, ONAP, RANPM e inventário de topologia.

**Pontos de atenção:**
- Exige uma máquina grande: o `it/dep` recomenda **64 GB de RAM, 20 vCPUs e 100 GB de disco**.
- A instalação demora mais, pelo número de imagens a baixar.

## Antes de usar outro flavour

- **Recursos:** o `it/dep` não publica requisitos por flavour. Todos, exceto o `standalone-nonrtric`, incluem partes do ONAP e precisam de mais memória.
- **Testes:** somente o `standalone-nonrtric` foi testado com este script. As demais descrições se baseiam nos arquivos de configuração oficiais.
- **Troca de flavour:** remova a instalação atual antes (veja [Remover](instalacao.md#remover)). Executar o script por cima atualiza a instalação existente.
- **Ajustes na configuração:** os arquivos ficam em `~/oran-sc/dep/smo-install/helm-override/NOME_DO_FLAVOUR/`. Edite-os antes da instalação; o script mantém suas mudanças enquanto a pasta existir.
- **Verificação:** confira também os outros namespaces com `kubectl get pods -A`.
