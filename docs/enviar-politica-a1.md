# Enviar uma política A1: do Non-RT RIC ao xApp

[← Voltar ao README](../README.md)

Neste roteiro, você cria uma **política A1** no Non-RT RIC e acompanha seu caminho até um **xApp** no Near-RT RIC.

Ao final, você saberá:

- a diferença entre **tipo de política** e **política**;
- qual componente participa de cada etapa;
- como confirmar se uma política foi aplicada;
- como descobrir em que ponto o envio falhou.

> **Situação do roteiro:** a conexão entre os dois RICs foi testada com a VM da Blueprint v1. As etapas de política foram montadas a partir do código dos componentes e ainda não foram executadas. A etapa 3, do xApp, é a mais incerta.

## 1. Entenda antes de executar

### O que é uma política A1?

É uma orientação do Non-RT RIC para o Near-RT RIC. Ela diz **o que se deseja**, como "mantenha o limite em 50", e não como fazer. Quem decide como agir é o xApp.

### Tipo e política

| Conceito | O que é | Comparação |
|---|---|---|
| **Tipo de política** | Define quais campos existem e quais valores são válidos | Um formulário em branco |
| **Política** | Um conjunto de valores que segue um tipo | O formulário preenchido |

Por isso o tipo precisa existir antes da política.

### O caminho da política

```text
     VM DO NON-RT RIC                        VM DO NEAR-RT RIC
         10.0.2.3                                10.0.2.15
┌───────────────────────┐   HTTP    ┌──────────────┐   RMR    ┌──────┐
│ Policy Management     │ ────────► │ A1 Mediator  │ ───────► │ xApp │
│ Service               │  (A1)     │              │ ◄─────── │      │
└───────────────────────┘           └──────────────┘ resposta └──────┘
           ▲
           │ curl
          você
```

1. Você envia a política ao **Policy Management Service** (PMS), no Non-RT RIC.
2. O PMS a repassa ao **A1 Mediator** pela interface A1.
3. O A1 Mediator confere se ela segue o tipo, guarda e a envia ao xApp por **RMR**, o sistema de mensagens interno do Near-RT RIC.
4. O xApp responde, e o estado da política passa a `ENFORCED`.

### Endereços usados nos exemplos

| VM | IP no exemplo |
|---|---|
| **Non-RT RIC** | `10.0.2.3` |
| **Near-RT RIC** (Blueprint v1) | `10.0.2.15` |

Se os seus forem diferentes, basta trocar o IP na etapa 0.

### O que vamos fazer

| Etapa | Onde | Resultado |
|---|---|---|
| 0. Preparar | Non-RT RIC | Conexão conferida |
| 1. Criar o tipo | Non-RT RIC | Tipo 1 no A1 Mediator |
| 2. Reconhecer o tipo | Non-RT RIC | Tipo 1 visível no PMS |
| 3. Instalar o xApp | **Near-RT RIC** | xApp pronto para receber |
| 4. Criar a política | Non-RT RIC | Política enviada |
| 5. Verificar | Os dois | Estado `ENFORCED` |

## 2. Pré-requisitos

- Near-RT RIC cadastrado e `AVAILABLE`. Se ainda não estiver, siga [Conectar um Near-RT RIC](conectar-near-rt-ric.md).
- A1 Mediator na versão 3.1.2 ou anterior. As versões 3.2.x têm uma [incompatibilidade conhecida](conectar-near-rt-ric.md#incompatibilidade-conhecida-com-o-near-rt-ric-da-o-ran-sc).
- `curl` e `jq` na VM do Non-RT RIC.

## 3. Passo a passo

Os arquivos deste roteiro também estão prontos em [examples/](../examples/). Criá-los à mão ajuda a entender cada campo.

### Etapa 0: prepare o terminal

**Onde:** VM do Non-RT RIC.

Guarde os endereços das duas APIs em variáveis. `localhost` é o Non-RT RIC, onde você está, e `10.0.2.15` é o Near-RT RIC:

```bash
PMS=http://localhost:30094/a1-policy/v2
A1=http://10.0.2.15:32080/a1mediator/a1-p
```

As variáveis só valem neste terminal. Se abrir outro, defina-as de novo.

Confira a conexão:

```bash
curl -s $PMS/rics | jq
```

Você deve ver algo assim:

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

Anote o `ric_id`: ele será usado na etapa 4.

### Etapa 1: crie o tipo de política

**Onde:** VM do Non-RT RIC.

**1.1. Escreva o tipo:**

```bash
cat > tipo-1.json <<'EOF'
{
  "name": "politica_teste",
  "description": "Tipo de politica para testes",
  "policy_type_id": 1,
  "create_schema": {
    "$schema": "http://json-schema.org/draft-07/schema#",
    "type": "object",
    "properties": {
      "limite": { "type": "integer", "minimum": 0, "maximum": 100 },
      "ativo": { "type": "boolean" }
    },
    "required": ["limite"],
    "additionalProperties": false
  }
}
EOF
```

**Entenda o arquivo:**

| Campo | Significado |
|---|---|
| `policy_type_id` | Número do tipo. Usamos 1 porque é o que o xApp da etapa 3 espera. |
| `create_schema` | As regras da política, no formato JSON Schema |
| `limite` | Campo de exemplo: número inteiro de 0 a 100 |
| `ativo` | Campo de exemplo: verdadeiro ou falso |
| `required` | Campos obrigatórios; aqui, só `limite` |
| `additionalProperties: false` | Recusa campos que não estejam na lista |

**1.2. Envie ao A1 Mediator:**

```bash
curl -i -X PUT $A1/policytypes/1 \
  -H 'Content-Type: application/json' \
  -d @tipo-1.json
```

**Resultado esperado:** `201`. O número no final da URL e o `policy_type_id` precisam ser iguais.

**1.3. Confirme:**

```bash
curl -s $A1/policytypes
```

**Resultado esperado:** `[1]`.

> **Por que enviar direto ao Near-RT RIC?** Na interface A1, o Non-RT RIC consulta os tipos, mas não os cria. Eles são definidos no Near-RT RIC, conforme o que os xApps sabem tratar.

### Etapa 2: espere o Non-RT RIC reconhecer o tipo

**Onde:** VM do Non-RT RIC.

O PMS consulta o Near-RT RIC a cada minuto. Aguarde até dois minutos e execute:

```bash
curl -s $PMS/rics | jq
```

**Resultado esperado:** `"state": "AVAILABLE"` e `"policytype_ids": ["1"]`.

Veja também as regras que o PMS leu:

```bash
curl -s $PMS/policy-types/1 | jq
```

> **Se o estado virar `UNAVAILABLE`,** o PMS não conseguiu ler o tipo. Confira a versão do A1 Mediator nos pré-requisitos.

### Etapa 3: instale o xApp

**Onde:** VM do **Near-RT RIC** (Blueprint v1, `10.0.2.15`).

Usaremos o `reactive-xapp`, do repositório do OpenRAN@Brasil. Ele recebe políticas do tipo 1 e confirma o recebimento.

**Por que antes da política?** Este xApp não busca as políticas do tipo 1 criadas antes de ele iniciar.

**3.1. Baixe o código:**

```bash
git clone https://github.com/LABORA-INF-UFG/openran-br-blueprint
cd openran-br-blueprint/blueprint_v0/reactive-xapp
```

Se o repositório já existir na VM, apenas entre na pasta.

**3.2. Ative o tratamento de políticas,** que vem desligado no código:

```bash
sed -i 's/#self.createHandlers()/self.createHandlers()/' src/reactivexapp.py
grep -n 'createHandlers()' src/reactivexapp.py
```

**Resultado esperado:** uma linha com `self.createHandlers()`, sem `#` na frente.

**3.3. Construa e instale:**

```bash
bash update_xapp.sh
```

O script monta a imagem e instala o xApp. Pode levar alguns minutos.

**3.4. Confirme:**

```bash
kubectl get pods -n ricxapp
```

**Resultado esperado:** um pod `ricxapp-reactivexapp-...` em `Running`, com `1/1`.

### Etapa 4: crie a política

**Onde:** VM do Non-RT RIC, no mesmo terminal da etapa 0.

**4.1. Escreva a política:**

```bash
cat > politica-1.json <<'EOF'
{
  "ric_id": "blueprint-v1",
  "policytype_id": "1",
  "policy_id": "politica-teste-1",
  "service_id": "teste-manual",
  "transient": false,
  "policy_data": {
    "limite": 50,
    "ativo": true
  }
}
EOF
```

**Entenda o arquivo:**

| Campo | Significado |
|---|---|
| `ric_id` | Para qual Near-RT RIC enviar; o mesmo da etapa 0 |
| `policytype_id` | O tipo que ela segue, aqui como texto: `"1"` |
| `policy_id` | Nome único da política, à sua escolha |
| `service_id` | Quem é o dono da política, como um rApp. Aqui, só uma identificação. |
| `transient` | `false` faz o PMS recriá-la se o Near-RT RIC for ressincronizado |
| `policy_data` | Os valores, que precisam respeitar as regras do tipo |

**4.2. Envie ao PMS:**

```bash
curl -i -X PUT $PMS/policies \
  -H 'Content-Type: application/json' \
  -d @politica-1.json
```

**Resultado esperado:** `201`. Se você reenviar a mesma política, a resposta será `200`, de atualização.

### Etapa 5: verifique o caminho completo

**5.1. No Non-RT RIC,** veja se o PMS guardou a política:

```bash
curl -s $PMS/policies/politica-teste-1 | jq
```

**5.2. No Non-RT RIC,** veja se ela chegou ao A1 Mediator:

```bash
curl -s $A1/policytypes/1/policies
```

**Resultado esperado:** `["politica-teste-1"]`.

**5.3. Na VM do Near-RT RIC,** veja se o xApp a recebeu:

```bash
kubectl logs -n ricxapp $(kubectl get pods -n ricxapp -o name | grep reactivexapp) | grep A1Policy
```

**Resultado esperado:** linhas com `Handler processed request` e `Response sent`.

**5.4. No Non-RT RIC,** veja o estado final:

```bash
curl -s $PMS/policies/politica-teste-1/status | jq
```

| Estado | Significado |
|---|---|
| `ENFORCED` | O xApp recebeu a política e confirmou |
| `NOT_ENFORCED` | A política existe, mas nenhum xApp confirmou |

> **O que `ENFORCED` não garante:** este xApp só confirma o recebimento e **não altera a rede**. Em um caso real, o xApp leria o `limite` e agiria sobre a rede pela interface E2.

## 4. Experimente

**Política inválida.** Troque o `limite` para 500, com outro nome, e envie:

```bash
jq '.policy_id = "politica-invalida" | .policy_data.limite = 500' politica-1.json > politica-invalida.json
curl -i -X PUT $PMS/policies \
  -H 'Content-Type: application/json' \
  -d @politica-invalida.json
```

O envio deve ser recusado com um erro, porque o tipo só aceita valores de 0 a 100. Quem recusa é o A1 Mediator.

**Sem xApp.** Crie uma política antes de instalar o xApp e compare o estado. Ela deve ser aceita, mas ficar em `NOT_ENFORCED`.

## 5. Se algo der errado

Siga a ordem do caminho da política e pare no primeiro ponto que falhar:

| Sintoma | Causa provável | O que fazer |
|---|---|---|
| Etapa 1 não retorna `201` | Tipo já existe ou números diferentes | Confira `curl -s $A1/policytypes` e o `policy_type_id` |
| `policytype_ids` continua vazio | O PMS ainda não consultou | Aguarde mais um minuto |
| RIC em `UNAVAILABLE` | Rede ou versão do A1 Mediator | Refaça os testes do [guia de conexão](conectar-near-rt-ric.md) |
| Lista de RICs vazia | Cadastro perdido após recriação do pod | Reenvie o cadastro do Near-RT RIC |
| Etapa 4 retorna `404` | `ric_id` ou tipo desconhecido pelo PMS | Compare com a saída da etapa 2 |
| Etapa 4 retorna `423` | RIC sincronizando ou indisponível | Aguarde até voltar a `AVAILABLE` |
| Etapa 4 recusa os dados | `policy_data` fora das regras | Compare com o `create_schema` |
| xApp em `CrashLoopBackOff` | Erro ao iniciar | Veja com `kubectl logs` na VM do Near-RT RIC |
| Estado `NOT_ENFORCED` | O xApp não recebeu ou não respondeu | Confira as etapas 3.2 e 5.3 |

## 6. Limpeza

Apague nesta ordem, pois um tipo em uso não pode ser removido.

**No Non-RT RIC:**

```bash
curl -i -X DELETE $PMS/policies/politica-teste-1
curl -i -X DELETE $A1/policytypes/1
```

**Na VM do Near-RT RIC:**

```bash
dms_cli uninstall reactivexapp ricxapp
```

## 7. Glossário

| Termo | Significado |
|---|---|
| **A1** | Interface entre o Non-RT RIC e o Near-RT RIC |
| **A1 Mediator** | Componente do Near-RT RIC que atende a interface A1 |
| **E2** | Interface entre o Near-RT RIC e os elementos da rede de acesso |
| **JSON Schema** | Padrão para descrever as regras de um documento JSON |
| **PMS** | *Policy Management Service*: gerencia as políticas no Non-RT RIC |
| **RMR** | *RIC Message Router*: troca de mensagens dentro do Near-RT RIC |
| **rApp** | Aplicação do Non-RT RIC |
| **xApp** | Aplicação do Near-RT RIC |
