# Fase 2 — obs-redis-01 (Redis Standalone)

**Host:** `obs-redis-01` · **IP:** `192.168.56.216` · **OS:** SLES 16 x86_64

> **Pré-requisito:** Fase 1 concluída — cluster Galera com `wsrep_cluster_size = 2`.

---

## 1. Registro e Repositórios

```bash
SUSEConnect -r <REGCODE>
SUSEConnect -p PackageHub/16.0/x86_64
zypper ref
```

---

## 2. Instalação

```bash
zypper in redis
```

---

## 3. Configuração

No SLES 16, Redis usa instâncias systemd (`redis@.service`).
O arquivo de configuração da instância `default` não é criado automaticamente.

```bash
cp /etc/redis/redis.default.conf.template /etc/redis/default.conf
chown redis:redis /etc/redis/default.conf
```

Edite `/etc/redis/default.conf` com os parâmetros para produção:

```bash
cat <<EOF >> /etc/redis/default.conf

# --- Bind na interface de rede interna ---
bind 192.168.56.216

# --- Autenticação obrigatória em multi-node ---
requirepass <senha-redis>

# --- Persistência AOF ---
appendonly yes
appendfilename "appendonly.aof"
appendfsync everysec

# --- Limite de memória (ajuste conforme RAM) ---
# Ver: docs/tuning.md — seção Redis
maxmemory 512mb
maxmemory-policy allkeys-lru
EOF
```

> Veja o arquivo versionado em [`configs/redis/default.conf`](../../configs/redis/default.conf).

---

## 4. Inicialização

```bash
systemctl enable --now redis@default.service

# Verificar
systemctl status redis@default.service
redis-cli -h 192.168.56.216 -a <senha-redis> ping
# Resposta esperada: PONG
```

---

## 5. Firewall

```bash
# Redis — apenas frontends e backend
for ip in 192.168.56.212 192.168.56.213 192.168.56.215; do
  firewall-cmd --permanent --add-rich-rule="
    rule family=\"ipv4\"
    source address=\"${ip}/32\"
    port protocol=\"tcp\" port=\"6379\" accept"
done

firewall-cmd --reload
```

---

## 6. Verificação

```bash
# Testar conexão autenticada
redis-cli -h 192.168.56.216 -a <senha-redis> ping

# Verificar persistência configurada
redis-cli -h 192.168.56.216 -a <senha-redis> config get appendonly

# Verificar bind correto
ss -tlnp | grep 6379
# Deve mostrar 192.168.56.216:6379, não 127.0.0.1
```

---

## Evolução para Redis Sentinel (HA)

Caso o ambiente exija Redis com failover automático, Sentinel requer
mínimo 3 nós (2 Redis + 1 Sentinel, ou 3 Sentinel). A configuração
do BSConfig.pm muda para usar a URI Sentinel em vez do endereço direto.
Esta evolução não está no escopo deste repositório mas está sinalizada
aqui para planejamento futuro.

---

## No Single-Node (obs-sles16)

No single-node, Redis escuta em `127.0.0.1` sem autenticação.
Aqui escuta em `192.168.56.216` com `requirepass` obrigatório.
O `BSConfig.local.pm` nos nós de backend e frontend deve usar:
```perl
$redisserver = 'redis://:<senha>@192.168.56.216:6379';
```
