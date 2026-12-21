# Solução de problemas

[← Voltar ao README](../README.md)

| Problema | O que fazer |
|---|---|
| `rode com seu usuário normal, sem sudo` | Execute sem `sudo` e fora da conta root. |
| `kubectl` não conecta ao cluster | Execute `export KUBECONFIG=~/.kube/microk8s-nonrtric.config` e confira com `sudo microk8s status`. |
| `kubectl` tenta um IP antigo, após a VM mudar de endereço | Veja [abaixo](#o-ip-da-vm-mudou). |
| Pod em `Pending`, `ImagePullBackOff` ou `CrashLoopBackOff` | Veja os eventos: `kubectl describe pod NOME_DO_POD -n nonrtric` |
| Erro dentro de um serviço | Veja os logs: `kubectl logs NOME_DO_POD -n nonrtric` |
| Pods em `Evicted`, `ContainerStatusUnknown` ou `Pending` em massa | Provável disco cheio. Veja [abaixo](#disco-cheio-diskpressure). |
| `DNS lookup error` ou `Temporary failure resolving` nos logs | Veja [abaixo](#pods-não-resolvem-nomes-externos). |
| `ImagePullBackOff` em imagens de `nexus3.onap.org:10001` | Veja [abaixo](#imagens-do-onap-não-baixam). |
| Painel abre, mas não lista nenhum RIC | Veja a limitação abaixo. |

## Disco cheio (`DiskPressure`)

Quando o disco enche, o Kubernetes remove pods e não aceita novos. Confirme:

```bash
df -h /
kubectl describe node | grep -E "Taints|DiskPressure"
```

Se aparecer `DiskPressure  True`, aumente o disco da VM. Depois, o Linux ainda precisa ocupar o espaço novo. Veja os nomes do disco, da partição e do volume com `lsblk` e ajuste o exemplo, que vale para o disco `xvda` com LVM na partição 3:

```bash
sudo growpart /dev/xvda 3
sudo pvresize /dev/xvda3
sudo lvextend -r -l +100%FREE /dev/ubuntu-vg/ubuntu-lv
df -h /
```

Se a instalação já tiver falhado, o mais simples é refazê-la.

> **Atenção:** o comando abaixo apaga o MicroK8s inteiro, com todas as aplicações e dados do cluster.

```bash
sudo snap remove --purge microk8s
./scripts/install-nonrtric.sh
```

## Pods não resolvem nomes externos

Acontece quando a VM só tem servidores DNS IPv6, pois os pods usam IPv4. Confira os servidores da VM:

```bash
resolvectl dns
```

Se só houver endereços IPv6, informe um DNS IPv4 na instalação, trocando `IP_DO_DNS` pelo servidor da sua rede:

```bash
DNS_SERVER=IP_DO_DNS ./scripts/install-nonrtric.sh
```

Prefira o DNS da sua rede a um público, como `8.8.8.8`. Os pods também tentam cada nome com o domínio de busca da VM no final, e um DNS público pode responder a esse nome de um jeito que faz a busca falhar em imagens Alpine.

Pods que falharam antes do ajuste podem não se recuperar sozinhos. Apague-os com `kubectl delete pod NOME_DO_POD -n NAMESPACE`, para que sejam recriados.

## Imagens do ONAP não baixam

Todos os flavours, exceto o `standalone-nonrtric`, usam imagens de `nexus3.onap.org:10001`. Teste o acesso na VM:

```bash
curl -v https://nexus3.onap.org:10001/v2/
```

- **Resposta 200 ou 401:** o servidor está acessível. Veja o erro com `kubectl describe pod NOME_DO_POD -n onap`.
- **`Connection reset by peer` ou tempo esgotado:** repita o teste em outra rede. Se lá funcionar, a sua rede bloqueia o acesso. Se não, o problema provavelmente é no servidor, e o Kubernetes continua tentando.

Se você só precisa do Non-RT RIC, use `standalone-nonrtric`, que não instala o ONAP.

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
