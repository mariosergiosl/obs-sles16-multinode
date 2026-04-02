# Fase 3 — obs-backend-01 (OBS Backend + Árbitro Galera)

**Host:** `obs-backend-01` · **IP:** `192.168.56.215` · **OS:** SLES 16 x86_64

Este nó concentra todos os daemons de backend do OBS e também executa
o árbitro Galera (`garbd`) — processo leve que garante quórum entre
obs-db-01 e obs-db-02 sem armazenar dados.

> **Pré-requisitos:**
> - Fase 1: Galera rodando com `wsrep_cluster_size = 2`
> - Fase 2: Redis e Memcached respondendo

---

## 1. Registro e Repositórios

```bash
SUSEConnect -r <REGCODE>
SUSEConnect -p PackageHub/16.0/x86_64

# Repositório OBS Unstable para SLES 16
zypper ar -f \
  https://download.opensuse.org/repositories/OBS:/Server:/Unstable/16.0/ \
  OBS-Server-Unstable

zypper ref
```

---

## 2. Instalação dos Pacotes OBS Backend

```bash
# Instalar apenas os componentes de backend — sem obs-api (que é frontend)
zypper in obs-server obs-worker
```

---

## 3. Árbitro Galera (garbd)

O `garbd` participa do quórum Galera sem armazenar dados.
Deve ser instalado e configurado **antes** de qualquer interrupção
planejada nos nós de DB.

```bash
# Instalar árbitro
zypper in galera

# Configurar
cat <<EOF > /etc/sysconfig/garbd
# Endereços dos nós Galera
GALERA_NODES="192.168.56.217:4567,192.168.56.218:4567"

# Nome do cluster (deve ser idêntico ao wsrep_cluster_name)
GALERA_GROUP="obs_galera_cluster"

# Opções adicionais
GALERA_OPTIONS=""

# Log
LOG_FILE="/var/log/garbd.log"
EOF

systemctl enable --now garbd.service
systemctl status garbd.service
```

Verificar quórum após garbd subir:

```bash
# Em obs-db-01 — cluster_size deve ser 3 agora
mysql -u root -p -e "SHOW STATUS LIKE 'wsrep_cluster_size';"
# wsrep_cluster_size | 3
```

---

## 4. Política SELinux

```bash
# Clonar ou copiar os arquivos de política do repositório
# e aplicar o script — apenas a política do obsredis (backend)
bash scripts/apply-selinux-policy.sh
```

Ver [`selinux.md`](../selinux.md) para detalhes por nó.

---

## 5. Configuração do BSConfig.pm

```bash
cat <<EOF > /usr/lib/obs/server/BSConfig.local.pm
package BSConfig;

# Redis — nó dedicado com autenticacao
\$redisserver = 'redis://:<senha-redis>@192.168.56.216:6379';

# MariaDB — apontar para db-01 (Galera aceita escrita em qualquer no)
# Em caso de falha do db-01, ajustar manualmente para db-02
# (failover automatico requer ProxySQL ou MaxScale — fora do escopo)
\$dbhost = '192.168.56.217';

1;
EOF

chown obsrun:obsrun /usr/lib/obs/server/BSConfig.local.pm
chmod 644 /usr/lib/obs/server/BSConfig.local.pm
```

---

## 6. Preparação do Storage

```bash
# Preparar estrutura de diretórios do OBS
systemctl start obsstoragesetup.service
systemctl start obsapisetup.service

# Ajustar permissões
chown -R obsrun:obsrun /srv/obs
```

---

## 7. Inicialização dos Serviços de Backend

```bash
systemctl enable --now \
  obsredis.service \
  obssrcserver.service \
  obsrepserver.service \
  obsdispatcher.service \
  obspublisher.service \
  obsscheduler.service \
  obsworker.service \
  obswarden.service
```

---

## 8. Firewall

```bash
# Source Server — frontends e workers
for ip in 192.168.56.212 192.168.56.213 192.168.56.219 192.168.56.220 192.168.56.221; do
  firewall-cmd --permanent --add-rich-rule="
    rule family=\"ipv4\"
    source address=\"${ip}/32\"
    port protocol=\"tcp\" port=\"5252\" accept"
done

# Repo Server — mesmas origens
for ip in 192.168.56.212 192.168.56.213 192.168.56.219 192.168.56.220 192.168.56.221; do
  firewall-cmd --permanent --add-rich-rule="
    rule family=\"ipv4\"
    source address=\"${ip}/32\"
    port protocol=\"tcp\" port=\"5352\" accept"
done

# Galera árbitro — apenas nós DB
for ip in 192.168.56.217 192.168.56.218; do
  firewall-cmd --permanent --add-rich-rule="
    rule family=\"ipv4\"
    source address=\"${ip}/32\"
    port protocol=\"tcp\" port=\"4567\" accept"
done

firewall-cmd --reload
```

---

## 9. Verificação

```bash
# Status dos serviços de backend
systemctl status \
  obsredis.service \
  obssrcserver.service \
  obsrepserver.service \
  obsdispatcher.service

# Verificar portas em escuta
ss -tlnp | grep -E ':(5252|5352)'

# Verificar conexão com Redis
redis-cli -h 192.168.56.216 -a <senha-redis> ping

# Verificar árbitro Galera
systemctl status garbd.service

# Logs do backend
tail -f /srv/obs/log/src_server.log
tail -f /srv/obs/log/rep_server.log
```

---

## No Single-Node (obs-sles16)

No single-node, backend e frontend coexistem no mesmo host.
Aqui o backend opera isolado — sem `obs-api`, sem Apache, sem Passenger.
Os `BSConfig` apontam para IPs externos em vez de `localhost`.
