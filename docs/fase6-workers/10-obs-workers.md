# Fase 6 — Workers OBS (obs-worker-01, 02, 03)

## Como o obsworker Funciona

O `obsworker` cria **chroots isolados** para cada build. O sistema operacional
do worker não precisa ser a mesma versão do pacote compilado — o OBS baixa
automaticamente o chroot correto (SLES 12 SP2, SLES 15, SLES 16, openSUSE etc.)
a partir dos repositórios configurados no servidor de backend.

**O que de fato diferencia workers é a arquitetura de CPU:**
Um worker x86_64 não compila para aarch64 — o hardware deve ser compatível.

| Worker | IP | Arquitetura | Compila para |
|--------|----|-------------|--------------|
| obs-worker-01 | 192.168.56.219 | x86_64 | SLES 12 SP2 → SLES 16, openSUSE |
| obs-worker-02 | 192.168.56.220 | x86_64 | Redundância / paralelismo |
| obs-worker-03 | 192.168.56.221 | aarch64 | SLES 15/16 ARM |

---

# obs-worker-01 e obs-worker-02 (x86_64)

**OS:** SLES 16 x86_64

> **Pré-requisito:** `obs-backend-01` com srcserver e repserver em escuta.

## 1. Registro e Repositórios

```bash
SUSEConnect -r <REGCODE>
SUSEConnect -p PackageHub/16.0/x86_64

zypper ar -f \
  https://download.opensuse.org/repositories/OBS:/Server:/Unstable/16.0/ \
  OBS-Server-Unstable

zypper ref
```

## 2. Instalação

```bash
# Apenas o agente worker — sem frontend ou backend completo
zypper in obs-worker
```

## 3. BSConfig.local.pm

```bash
cat <<EOF > /usr/lib/obs/server/BSConfig.local.pm
package BSConfig;

# Apontar para o Backend Node
our \$srcserver  = 'http://192.168.56.215:5252';
our \$reposerver = 'http://192.168.56.215:5352';

1;
EOF

chown obsrun:obsrun /usr/lib/obs/server/BSConfig.local.pm
chmod 644 /usr/lib/obs/server/BSConfig.local.pm
```

## 4. Preparação de Storage para Builds

```bash
# O worker usa /var/cache/obs para chroots de build
# Recomendado: volume dedicado com XFS
mkdir -p /var/cache/obs/worker
chown -R obsrun:obsrun /var/cache/obs
```

## 5. Inicialização

```bash
systemctl enable --now obsworker.service
systemctl status obsworker.service
```

## 6. Firewall

O worker faz conexões de saída para o backend — não precisa de portas abertas
para entrada. Apenas garantir que o firewall permite saída para 5252 e 5352.

```bash
# Verificar conectividade com o backend
nc -zv 192.168.56.215 5252
nc -zv 192.168.56.215 5352
```

## 7. Verificação

```bash
# Log do worker — deve mostrar conexão com o dispatcher
tail -f /srv/obs/log/worker.log

# O dispatcher em obs-backend-01 deve reconhecer o worker
# Em obs-backend-01:
#   tail -f /srv/obs/log/dispatcher.log | grep worker
```

---

# obs-worker-03 (aarch64)

**OS:** SLES 16 aarch64
**IP:** 192.168.56.221

> **Sobre SLES 16 em aarch64:** O SLES 16 é suportado oficialmente em
> hardware ARM (aarch64). Se não houver hardware ARM disponível, este worker
> pode ser substituído por emulação via QEMU — porém emulação não é documentada
> aqui pois não é representativa de produção.

## Instalação e Configuração

O processo é **idêntico** ao dos workers x86_64.
A diferença é apenas o hardware e o código de arquitetura registrado
automaticamente pelo obsworker ao conectar ao dispatcher:

```bash
# Os mesmos comandos dos workers x86_64:
SUSEConnect -r <REGCODE>
SUSEConnect -p PackageHub/16.0/x86_64   # adaptar se necessário para aarch64
zypper ar -f \
  https://download.opensuse.org/repositories/OBS:/Server:/Unstable/16.0/ \
  OBS-Server-Unstable
zypper ref
zypper in obs-worker

cat <<EOF > /usr/lib/obs/server/BSConfig.local.pm
package BSConfig;
our \$srcserver  = 'http://192.168.56.215:5252';
our \$reposerver = 'http://192.168.56.215:5352';
1;
EOF

chown obsrun:obsrun /usr/lib/obs/server/BSConfig.local.pm
chmod 644 /usr/lib/obs/server/BSConfig.local.pm
systemctl enable --now obsworker.service
```

## Verificação da Arquitetura

Após o worker conectar, verifique no OBS Admin que ele aparece como `aarch64`:

```bash
# Na WebUI do OBS — Admin → Workers
# Ou via API:
curl -sk https://192.168.56.209/worker | grep -i aarch64
```

---

## Escalabilidade dos Workers

Para adicionar novos workers x86_64, repita o processo do obs-worker-01
em qualquer novo nó. O dispatcher em obs-backend-01 detecta automaticamente
novos workers e distribui builds. Não há configuração centralizada a alterar.

Para workers de outras arquiteturas (ex: RISC-V, s390x), o processo é idêntico —
o obsworker reporta a arquitetura do hardware ao registrar no dispatcher.
