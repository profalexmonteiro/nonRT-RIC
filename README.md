# Non-RT RIC em MicroK8s

Scripts e guias para instalar o **Non-RT RIC** da O-RAN Software Community (O-RAN SC) em uma única máquina Ubuntu e conectá-lo a um **Near-RT RIC** pela interface A1.

> **Uso:** laboratório, ensino e testes. Não use em produção: os serviços ficam expostos sem autenticação.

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

Nesta instalação não há um Near-RT RIC real. Seis **simuladores A1** ocupam o lugar dele. Para usar um real, veja [Conectar um Near-RT RIC](docs/conectar-near-rt-ric.md).

## Requisitos

| Item | Necessário |
|---|---|
| Sistema | Ubuntu 22.04 LTS |
| Arquitetura | x86_64 |
| Usuário | Comum, com permissão de `sudo` (não execute como root) |
| Rede | Acesso à internet |

**Recursos de hardware:** o projeto `it/dep` recomenda 64 GB de RAM, 20 vCPUs e 100 GB de disco, mas para o SMO completo. O perfil padrão do script instala só o Non-RT RIC e já rodou em uma VM com 7 vCPUs e 8 GB de RAM.

## Início rápido

**1. Instale:**

```bash
git clone https://github.com/profalexmonteiro/nonRT-RIC.git
cd nonRT-RIC
./scripts/install-nonrtric.sh
```

Não use `sudo` na frente do comando; o script pede a senha quando precisa. Quando ele perguntar o **flavour** (perfil de instalação), pressione Enter para usar o recomendado, `standalone-nonrtric`.

**2. Confira.** Após alguns minutos, todos os pods devem estar em `Running`, exceto o `oran-nonrtric-kong-init-migrations`, que termina como `Completed`:

```bash
kubectl get pods -n nonrtric
```

**3. Abra o painel** no navegador, trocando `10.0.2.3` pelo IP da sua VM:

```text
http://10.0.2.3:30091
```

O painel não pede login. Se ele não abrir, veja [Acessar pela web](docs/acesso-web.md).

## Documentação

Siga nesta ordem se for seu primeiro contato:

| Guia | Conteúdo |
|---|---|
| [1. Instalação em detalhe](docs/instalacao.md) | Etapas do script, opções, componentes, verificação e remoção |
| [2. Flavours](docs/flavours.md) | Comparação dos cinco perfis de instalação |
| [3. Acessar pela web](docs/acesso-web.md) | Painel, portas, túnel SSH, logins e senhas |
| [4. Conectar um Near-RT RIC](docs/conectar-near-rt-ric.md) | Compatibilidade entre releases, cadastro e Blueprint v1 |
| [5. Enviar uma política A1](docs/enviar-politica-a1.md) | Roteiro didático, do tipo de política ao xApp |
| [Solução de problemas](docs/solucao-de-problemas.md) | Erros comuns e limitações conhecidas |

## Endereços usados nos exemplos

Este README e os guias usam os endereços abaixo:

| VM | IP no exemplo |
|---|---|
| **Non-RT RIC** | `10.0.2.3` |
| **Near-RT RIC** (Blueprint v1) | `10.0.2.15` |

Se os seus forem diferentes, troque-os nos comandos. Para descobrir o IP, execute `hostname -I` em cada VM e use o primeiro endereço. `localhost` sempre indica a própria VM em que o comando é executado.

## Estrutura do repositório

```text
nonRT-RIC/
├── README.md
├── docs/                              Guias
├── examples/                          Modelos de configuração
│   ├── near-rt-ric.json               Cadastro de um Near-RT RIC
│   ├── tipo-1.json                    Tipo de política A1
│   └── politica-1.json                Política A1
└── scripts/
    ├── install-nonrtric.sh            Instala o Non-RT RIC
    ├── cadastrar-near-rt-ric.sh       Cadastra um Near-RT RIC
    └── ajustar-a1-blueprint-v1.sh     Ajusta o A1 Mediator da Blueprint v1
```

| Script | Onde executar |
|---|---|
| `install-nonrtric.sh` | VM do Non-RT RIC |
| `cadastrar-near-rt-ric.sh` | VM do Non-RT RIC |
| `ajustar-a1-blueprint-v1.sh` | VM do Near-RT RIC (Blueprint v1) |

## Referências

- [O-RAN Software Community](https://o-ran-sc.org)
- [Documentação do Non-RT RIC](https://docs.o-ran-sc.org/projects/o-ran-sc-nonrtric/en/latest/)
- [Código do it/dep](https://gerrit.o-ran-sc.org/r/it/dep)
- [MicroK8s](https://microk8s.io/docs)
- [OpenRAN@Brasil Blueprint](https://github.com/LABORA-INF-UFG/openran-br-blueprint)
