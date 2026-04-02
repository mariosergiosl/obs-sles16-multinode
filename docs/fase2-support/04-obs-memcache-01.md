# Fase 2 — obs-memcache-01 (Memcached Dedicado)

**Host:** `obs-memcache-01` · **IP:** `192.168.56.214` · **OS:** SLES 16 x86_64

O Memcached armazena sessões Rails compartilhadas entre os dois frontends.
Sem ele, um usuário autenticado no frontend-01 seria deslogado ao ser
roteado para o frontend-02 pelo NGINX.

> **Pré-requisito:** Fase 1 concluída.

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
zypper in memcached
```

---

## 3. Configuração

Edite `/etc/sysconfig/memcached`:

```bash
cat <<EOF > /etc/sysconfig/memcached
# Interface de escuta — apenas rede interna
MEMCACHED_PARAMS="-l 192.168.56.214"

# Porta padrão
PORT="11211"

# Usuário de execução
USER="memcached"

# Memória alocada (ajuste conforme RAM disponível)
# Ver: docs/tuning.md — seção Memcached
CACHESIZE="512"

# Conexões simultâneas máximas
MAXCONN="1024"
EOF
```

> Veja o arquivo versionado em [`configs/memcached/memcached.conf`](../../configs/memcached/memcached.conf).

---

## 4. Inicialização

```bash
systemctl enable --now memcached.service

# Verificar
systemctl status memcached.service
ss -tlnp | grep 11211
# Deve mostrar 192.168.56.214:11211
```

---

## 5. Firewall

```bash
# Memcached — apenas frontends
for ip in 192.168.56.212 192.168.56.213; do
  firewall-cmd --permanent --add-rich-rule="
    rule family=\"ipv4\"
    source address=\"${ip}/32\"
    port protocol=\"tcp\" port=\"11211\" accept"
done

firewall-cmd --reload
```

---

## 6. Verificação

```bash
# Testar conexão via netcat
echo "stats" | nc 192.168.56.214 11211 | head -10

# Verificar parâmetros importantes na saída:
# STAT limit_maxbytes  → memória configurada em bytes
# STAT listen_disabled_num → se > 0, atingiu max conexões
```

---

## No Single-Node (obs-sles16)

No single-node, Memcached escuta em `127.0.0.1`.
Aqui escuta em `192.168.56.214` e é apontado por ambos os frontends.
A configuração Rails em cada frontend aponta para este IP:
```yaml
# config/environments/production.rb nos frontends
config.cache_store = :mem_cache_store, "192.168.56.214:11211"
```
