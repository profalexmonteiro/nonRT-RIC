# Acessar pela web

[← Voltar ao README](../README.md)

Os exemplos usam `10.0.2.3` como IP da VM do Non-RT RIC. Troque-o pelo seu.

## 1. Descubra o IP da máquina

```bash
hostname -I
```

Exemplo de saída:

```text
10.0.2.3 10.1.137.64
```

O primeiro endereço é o da VM, aqui `10.0.2.3`. O `10.1.x.x` é interno do Kubernetes e não serve para o acesso.

## 2. Abra o painel

```text
http://10.0.2.3:30091
```

Use `http://`, não `https://`. **O painel não pede login.**

## 3. Se o painel não abrir de outro computador

Endereços `10.0.2.x`, como os dos exemplos, pertencem à rede interna do VirtualBox. Eles funcionam entre as VMs da mesma **Rede NAT**, mas não a partir do seu computador.

**Opção A: redirecionar a porta no VirtualBox.** Crie esta regra de redirecionamento:

| Protocolo | IP do hospedeiro | Porta do hospedeiro | IP do convidado | Porta do convidado |
|---|---|---|---|---|
| TCP | `127.0.0.1` | 30091 | `10.0.2.3` | 30091 |

O local depende do modo de rede da VM:

- **Rede NAT** (várias VMs na mesma rede): nas configurações da própria Rede NAT, no gerenciador de redes do VirtualBox.
- **NAT** (uma VM isolada): em *Configurações → Rede → Avançado → Redirecionamento de Portas* da VM.

**Opção B: criar um túnel SSH.** No seu computador, execute:

```bash
ssh -L 30091:localhost:30091 USUARIO@ENDERECO_SSH
```

`ENDERECO_SSH` é o mesmo que você já usa para conectar à máquina. Se a porta SSH não for a 22, acrescente `-p PORTA`.

Nas duas opções, abra `http://localhost:30091` no seu computador.

## Portas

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

## Kong Manager (opcional)

A interface do Kong busca os dados na porta 8001 do mesmo endereço, que não é exposta. Por isso, aberta diretamente, ela carrega sem dados. Use um túnel SSH para as duas portas, trocando `PORTA_MANAGER` pela porta externa correspondente à 8002:

```bash
ssh -L 8001:localhost:32081 -L 8002:localhost:PORTA_MANAGER USUARIO@ENDERECO_SSH
```

Depois, abra `http://localhost:8002`.

## Login e senha padrão

| Serviço | Usuário | Senha |
|---|---|---|
| Painel web | não há | não há |
| APIs (portas 30093 a 30095 e 32080) | não há | não há |
| Kong Admin e Kong Manager | não há | não há |
| PostgreSQL (interno) | `kong` | `kong` |

O PostgreSQL só é acessível dentro do cluster; você não precisa dessa senha para usar o painel.

> **Atenção:** qualquer pessoa com acesso à rede da máquina pode usar o painel e administrar o Kong. Mantenha a máquina em uma rede privada ou restrinja as portas no firewall.
