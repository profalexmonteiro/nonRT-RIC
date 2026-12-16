# Solução de problemas

[← Voltar ao README](../README.md)

| Problema | O que fazer |
|---|---|
| `rode com seu usuário normal, sem sudo` | Execute sem `sudo` e fora da conta root. |
| `kubectl` não conecta ao cluster | Execute `export KUBECONFIG=~/.kube/microk8s-nonrtric.config` e confira com `sudo microk8s status`. |
| `kubectl` tenta um IP antigo, após a VM mudar de endereço | Veja [abaixo](#o-ip-da-vm-mudou). |
| Pod em `Pending`, `ImagePullBackOff` ou `CrashLoopBackOff` | Veja os eventos: `kubectl describe pod NOME_DO_POD -n nonrtric` |
| Erro dentro de um serviço | Veja os logs: `kubectl logs NOME_DO_POD -n nonrtric` |
| Painel abre, mas não lista nenhum RIC | Veja a limitação abaixo. |

## O IP da VM mudou

O acesso ao cluster guarda o IP que a VM tinha na instalação. Se ele mudar, por exemplo de `10.0.2.15` para `10.0.2.3`, o `kubectl` mostra:

```text
The connection to the server 10.0.2.15:16443 was refused
```

Na VM do **Non-RT RIC**, aponte o `kubectl` para a própria máquina:

```bash
sed -i -E 's#(server: https://)[^:]+:16443#\1127.0.0.1:16443#' ~/.kube/microk8s-nonrtric.config
kubectl get pods -n nonrtric
```

Os comandos `kubectl exec` e `kubectl logs` ainda podem falhar, porque o certificado interno do MicroK8s continua com o IP antigo. O painel e as APIs não dependem disso. Para evitar o problema, fixe o IP da VM.

## Limitação conhecida: lista de RICs vazia

Na versão testada, os simuladores A1 rodam, mas não aparecem no painel, e esta consulta retorna `{"rics":[]}`:

```bash
curl http://localhost:30094/a1-policy/v2/rics
```

O motivo é uma divergência de caminhos no chart. O arquivo `application_configuration.json`, que lista os simuladores, é copiado para `/var/policy-management-service`, mas o serviço o procura em `/opt/app/policy-agent/data`. A instalação em si está correta.
