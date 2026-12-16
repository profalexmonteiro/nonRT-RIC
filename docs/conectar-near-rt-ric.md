# Conectar um Near-RT RIC

[← Voltar ao README](../README.md)

Este guia mostra como cadastrar um **Near-RT RIC** real no Non-RT RIC instalado por este repositório. Antes, conclua a [instalação](instalacao.md).

> **Situação deste roteiro:** a conexão foi testada com a VM da Blueprint v1 do OpenRAN@Brasil e o A1 Mediator 3.1.2, ainda sem tipos de política. A compatibilidade das demais versões foi avaliada pelo código. Leia a [incompatibilidade conhecida](#incompatibilidade-conhecida-com-o-near-rt-ric-da-o-ran-sc) antes de começar.

## Endereços usados nos exemplos

| VM | IP no exemplo |
|---|---|
| **Non-RT RIC** | `10.0.2.3` |
| **Near-RT RIC** (Blueprint v1) | `10.0.2.15` |

Se os seus forem diferentes, troque-os nos comandos. Confira com `hostname -I` em cada VM, pois é fácil inverter os dois.

## Onde configurar o endereço?

**Só no Non-RT RIC.** Nas políticas A1, é ele que inicia a conexão:

```text
┌─────────────┐   HTTP (A1 Policy)   ┌──────────────┐
│ Non-RT RIC  │ ───────────────────► │ Near-RT RIC  │
│   cliente   │                      │   servidor   │
│  10.0.2.3   │                      │  10.0.2.15   │
└─────────────┘                      └──────────────┘
 cadastre aqui                        só precisa estar
 o endereço                           acessível pela rede
```

| Onde | O que fazer |
|---|---|
| **Non-RT RIC** | Cadastrar o nome e a URL A1 do Near-RT RIC |
| **Near-RT RIC** | Expor o A1 Mediator e liberar a porta no firewall |

**Exceção:** no serviço **A1-EI** (*Enrichment Information*), o Near-RT RIC pede dados ao Non-RT RIC e também precisa do endereço dele. Este guia não cobre esse caso.

## Quais releases funcionam juntas?

A compatibilidade depende da versão do **A1 Mediator**, o componente do Near-RT RIC que atende a interface A1. A tabela vale para o Non-RT RIC instalado por este repositório (release N, serviço de políticas 2.11.0):

| Release do Near-RT RIC | A1 Mediator | Caminho A1 | Compatibilidade esperada |
|---|---|---|---|
| Cherry | 2.1.9 | `/a1-p` | ✅ Compatível |
| Dawn, E e F | 2.5.0 a 2.5.2 | `/a1-p` | ✅ Compatível |
| G | 3.0.1 | `/a1-p` | ✅ Compatível |
| **H** | 3.1.2 | `/a1-p` | ✅ **Compatível (recomendada)** |
| I, J, K e L | 3.2.2 | `/A1-P/v2` | ⚠️ Falha se houver tipos de política |
| M | 3.2.3 | `/A1-P/v2` | ⚠️ Falha se houver tipos de política |

As versões são as das receitas oficiais de instalação (`ric-dep`), que vão até a release M. A compatibilidade foi avaliada pela leitura do código, não por testes. A causa da falha está em [incompatibilidade conhecida](#incompatibilidade-conhecida-com-o-near-rt-ric-da-o-ran-sc).

Para ver a versão em uso, execute na máquina do Near-RT RIC:

```bash
kubectl get pods -n ricplt -o jsonpath='{range .items[*]}{.spec.containers[*].image}{"\n"}{end}' | grep ric-plt-a1
```

## Caminho rápido: scripts

| Script | Onde rodar | O que faz |
|---|---|---|
| [ajustar-a1-blueprint-v1.sh](../scripts/ajustar-a1-blueprint-v1.sh) | VM do Near-RT RIC (Blueprint v1) | Troca o A1 Mediator 3.2.2 pelo 3.1.2. Se a nova versão não subir, restaura a anterior. |
| [cadastrar-near-rt-ric.sh](../scripts/cadastrar-near-rt-ric.sh) | VM do Non-RT RIC | Testa a conexão, verifica a compatibilidade, cadastra e aguarda o estado `AVAILABLE`. |

**1. Na VM da blueprint.** Crie um *snapshot*, clone este repositório nela e execute, na pasta dele:

```bash
./scripts/ajustar-a1-blueprint-v1.sh
```

Para voltar à versão original, use `./scripts/ajustar-a1-blueprint-v1.sh desfazer`.

**2. Na VM do Non-RT RIC**, informe o IP, um nome e os elementos de rede:

```bash
./scripts/cadastrar-near-rt-ric.sh 10.0.2.15 blueprint-v1 gnb_1
```

O script mantém os RICs já cadastrados e pede confirmação se houver políticas que possam ser apagadas. Se o pod do serviço de políticas for recriado, rode-o de novo.

As duas VMs precisam se enxergar; veja [Rede entre as duas VMs](#rede-entre-as-duas-vms). As seções seguintes explicam o mesmo processo manualmente.

## Antes de começar

Você precisa de:

- O IP do Near-RT RIC; nos exemplos, `10.0.2.15`.
- Acesso de rede da máquina do Non-RT RIC até ele.
- O serviço de políticas (porta 30094). O flavour `ranpm` não o instala.

> **Atenção: políticas existentes podem ser apagadas.** Ao sincronizar, o Non-RT RIC remove do Near-RT RIC as políticas A1 que ele não conhece, como as criadas manualmente ou por outro sistema. Não cadastre um Near-RT RIC em uso sem antes salvar suas políticas.

## Passo 1: descubra a URL A1

**Na máquina do Near-RT RIC** da O-RAN SC, confira os serviços:

```bash
kubectl get svc -A | grep -E 'a1mediator|kong'
```

O A1 Mediator usa a porta interna 10000. Na instalação padrão, o Kong o expõe na porta 32080, com o prefixo `/a1mediator`.

**Na máquina do Non-RT RIC**, teste o acesso:

```bash
# Releases até a H
curl -i http://10.0.2.15:32080/a1mediator/a1-p/policytypes

# Release I ou mais nova
curl -i http://10.0.2.15:32080/a1mediator/A1-P/v2/policytypes
```

| Resultado | Significado |
|---|---|
| `200` com uma lista, como `[]` ou `[20008]` | Tudo certo; vá para o passo 2. |
| `404` | O caminho está errado ou o Kong não repassa o endereço corretamente. Confira a rota do A1 Mediator. |
| `Connection refused` ou tempo esgotado | Verifique IP, porta, firewall e se os pods estão ativos. |

A **URL base** é a parte anterior a `/a1-p` ou `/A1-P/v2`. O Non-RT RIC descobre sozinho qual dos dois usar. No exemplo: `http://10.0.2.15:32080/a1mediator`.

## Passo 2: crie o arquivo de cadastro

Na máquina do Non-RT RIC, crie o arquivo `near-rt-ric.json`, com o endereço do **Near-RT RIC** em `baseUrl`:

```json
{
  "config": {
    "ric": [
      {
        "name": "blueprint-v1",
        "baseUrl": "http://10.0.2.15:32080/a1mediator",
        "managedElementIds": ["gnb_1"]
      }
    ]
  }
}
```

| Campo | O que é |
|---|---|
| `name` | Nome do RIC, à sua escolha. Aparece no painel. |
| `baseUrl` | URL base do passo 1, sem `/a1-p` ou `/A1-P/v2` e sem barra no final. |
| `managedElementIds` | Identificadores dos elementos de rede (como gNBs) controlados por esse RIC. Troque `gnb_1` pelos seus. |

Há um modelo pronto em [examples/near-rt-ric.json](../examples/near-rt-ric.json). Guarde o seu arquivo: você vai precisar dele de novo se o pod reiniciar.

## Passo 3: envie o cadastro

```bash
curl -i -X PUT http://localhost:30094/a1-policy/v2/configuration \
  -H 'Content-Type: application/json' \
  -d @near-rt-ric.json
```

O esperado é `200`.

- **O envio substitui toda a configuração.** Para ter vários RICs, coloque todos na lista `ric` do mesmo arquivo.
- **O cadastro se perde quando o pod é recriado.** O serviço grava em uma pasta que não é persistente, o mesmo problema descrito em [lista de RICs vazia](solucao-de-problemas.md#limitação-conhecida-lista-de-rics-vazia). Se isso acontecer, repita este passo.

## Passo 4: confira

Aguarde até dois minutos e consulte:

```bash
curl -s http://localhost:30094/a1-policy/v2/rics | jq
```

Resultado esperado:

```json
{
  "rics": [
    {
      "ric_id": "blueprint-v1",
      "managed_element_ids": ["gnb_1"],
      "state": "AVAILABLE",
      "policytype_ids": []
    }
  ]
}
```

| Campo `state` | Significado |
|---|---|
| `AVAILABLE` | Conectado e pronto para receber políticas |
| `SYNCHRONIZING` | Sincronizando; consulte de novo em instantes |
| `UNAVAILABLE` | Cadastrado, mas a comunicação A1 falhou |

O RIC também deve aparecer no painel, em `http://10.0.2.3:30091`.

Se o estado for `UNAVAILABLE`, veja o motivo nos logs:

```bash
kubectl logs -n nonrtric policymanagementservice-0 --tail=50
```

## Incompatibilidade conhecida com o Near-RT RIC da O-RAN SC

**Afeta as releases I a M.** O cadastro pode ficar em `UNAVAILABLE` **mesmo com a rede correta** se houver tipos de política registrados no Near-RT RIC.

O motivo é o formato desses tipos:

| Lado | Campo com a definição do tipo |
|---|---|
| A1 Mediator da O-RAN SC | `create_schema` |
| Non-RT RIC (versão 2.11.0, API A1 v2) | `policySchema` |

Desde a release I, os dois usam o caminho `/A1-P/v2`, por isso o Non-RT RIC trata o A1 Mediator como um servidor A1 v2 padrão. Ao ler um tipo de política, porém, não encontra o campo esperado e interrompe a sincronização. Até a release H, o caminho `/a1-p` permite ao Non-RT RIC reconhecer o formato da O-RAN SC e ler o campo certo.

**Como identificar:** o passo 1 retorna uma lista com itens, como `[20008]`, e o log mostra `Unexpected response for policy type`.

**O que fazer:** nenhum ajuste no cadastro resolve. As alternativas são:

- Trocar só o A1 Mediator pela versão 3.1.2, como mostrado na [Blueprint v1](#usar-com-a-vm-da-blueprint-v1-do-openranbrasil).
- Usar o Near-RT RIC na **release H** ou anterior.
- Usar um Near-RT RIC de outro fornecedor que siga o formato A1 v2 padrão.
- Colocar entre os dois um adaptador que converta o formato.
- Criar um cliente A1 próprio, indicado no campo `customAdapterClass` do cadastro.

## Usar com a VM da Blueprint v1 do OpenRAN@Brasil

A VM da [Blueprint v1](https://github.com/LABORA-INF-UFG/openran-br-blueprint/wiki/OpenRAN@Brasil-Blueprint-v1) traz o Near-RT RIC na **release I**, com o A1 Mediator **3.2.2**. Ela é afetada pela incompatibilidade acima.

A solução proposta é voltar apenas o A1 Mediator para a versão **3.1.2**, da release H. O restante da VM não muda.

> **Testado na Blueprint v1:** após a troca, o RIC ficou `AVAILABLE`. A leitura de tipos de política ainda não foi testada. Crie um *snapshot* da VM antes de começar.

Execute os comandos **dentro da VM da blueprint**.

**1. Confira os nomes do deployment e do contêiner:**

```bash
kubectl get deploy -n ricplt -o wide | grep a1mediator
```

Os comandos seguintes supõem `deployment-ricplt-a1mediator` e `container-ricplt-a1mediator`. Se os seus forem diferentes, ajuste-os.

**2. Troque a versão.** O comando também corrige o endereço da verificação de saúde, que mudou entre as versões. Sem isso, o pod reiniciaria sem parar:

```bash
kubectl patch deployment deployment-ricplt-a1mediator -n ricplt -p '
spec:
  template:
    spec:
      containers:
      - name: container-ricplt-a1mediator
        image: nexus3.o-ran-sc.org:10002/o-ran-sc/ric-plt-a1:3.1.2
        livenessProbe:
          httpGet:
            path: /a1-p/healthcheck
        readinessProbe:
          httpGet:
            path: /a1-p/healthcheck
'
```

**3. Aguarde e confira:**

```bash
kubectl rollout status deployment/deployment-ricplt-a1mediator -n ricplt
curl -i http://localhost:32080/a1mediator/a1-p/policytypes
```

O esperado é `200` com uma lista. Depois, siga os passos 1 a 4 deste guia usando o caminho `/a1-p`.

**Para desfazer:**

```bash
kubectl rollout undo deployment/deployment-ricplt-a1mediator -n ricplt
```

**Efeito colateral:** scripts ou aplicações que chamam o A1 Mediator por `/A1-P/v2` deixam de funcionar e precisam usar `/a1-p`.

### Rede entre as duas VMs

Dois modos do VirtualBox têm nomes parecidos, mas se comportam de formas diferentes:

| Modo | As VMs se enxergam? | IPs |
|---|---|---|
| **NAT** | ❌ Não | Cada VM fica isolada, em geral com o mesmo IP (`10.0.2.15`) |
| **Rede NAT** | ✅ Sim | Cada VM tem o seu: `10.0.2.3` e `10.0.2.15` nos exemplos |

Para usar a configuração dos exemplos, coloque as duas VMs na **mesma Rede NAT**. Depois, teste a partir da VM do Non-RT RIC:

```bash
ping -c 3 10.0.2.15
curl -i http://10.0.2.15:32080/a1mediator/a1-p/policytypes
```

**Evite que os IPs mudem.** Eles são distribuídos por DHCP. Se o `10.0.2.15` da blueprint mudar, o cadastro deixa de funcionar, e o Kubernetes dela também pode falhar. Se o da VM do Non-RT RIC mudar, veja [O IP da VM mudou](solucao-de-problemas.md#o-ip-da-vm-mudou). O mais seguro é fixar os dois.

## Próximo passo: enviar uma política

Com o RIC em `AVAILABLE`, siga o roteiro [Enviar uma política A1](enviar-politica-a1.md).

## Testar sem um Near-RT RIC

Para praticar o cadastro, use um dos simuladores já instalados (nos flavours que os incluem). Siga os passos 2 a 4 com esta URL base:

```json
"baseUrl": "http://a1-sim-std2-0.nonrtric:8085"
```

Se o simulador ficar `AVAILABLE` e o Near-RT RIC não, o problema está na rede ou no Near-RT RIC, e não neste lado.

## Outros cuidados

- **Os dois RICs na mesma máquina:** ambos usam a porta 32080 por padrão. Em um mesmo cluster, mude a porta de um deles.
- **Near-RT RIC em outro computador:** os endereços `10.0.2.x` só valem dentro do mesmo VirtualBox. Nesse caso, use *bridge* ou redirecionamento de portas na VM do Near-RT RIC.
- **Segurança:** a conexão deste roteiro é HTTP, sem criptografia nem autenticação. Use apenas em rede de laboratório.
