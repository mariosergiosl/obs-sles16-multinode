# Tuning — Otimização de Performance

Parâmetros de tuning para todos os componentes do stack OBS multi-node.
Valores de referência baseados em nós com **4 vCPU e 8 GB RAM**.
Ajuste proporcionalmente conforme o hardware disponível.

---

## MariaDB / Galera

Arquivo: `/etc/my.cnf.d/galera.cnf` em obs-db-01 e obs-db-02.

```ini
[mysqld]

# --- InnoDB Buffer Pool ---
# Regra: 60-70% da RAM dedicada ao nó DB
# 8 GB RAM → 5-6 GB buffer pool
innodb_buffer_pool_size     = 5G
innodb_buffer_pool_instances = 4      # 1 instância por GB, máx 8

# --- InnoDB Log ---
innodb_log_file_size        = 512M    # maior = menos flush, mais recovery
innodb_log_buffer_size      = 64M
innodb_flush_log_at_trx_commit = 2    # 1=mais seguro, 2=mais rápido (padrão prod Galera)

# --- Galera Performance ---
sync_binlog                 = 0       # Galera garante durabilidade, não precisa binlog sync
innodb_autoinc_lock_mode    = 2       # obrigatório para Galera

# --- Conexões ---
max_connections             = 300     # (nó frontends × pool_size) + margem
wait_timeout                = 600
interactive_timeout         = 600

# --- Query Cache (desativar em Galera) ---
query_cache_type            = 0
query_cache_size            = 0

# --- Thread Pool ---
thread_handling             = pool-of-threads
thread_pool_size            = 16      # 4× número de vCPUs

# --- Tabelas temporárias ---
tmp_table_size              = 64M
max_heap_table_size         = 64M

# --- Sort e Join ---
sort_buffer_size            = 4M
join_buffer_size            = 4M
read_buffer_size            = 2M
read_rnd_buffer_size        = 2M
```

**Verificação de eficiência do buffer pool:**
```bash
mysql -u root -p -e "
  SHOW STATUS LIKE 'Innodb_buffer_pool_read_requests';
  SHOW STATUS LIKE 'Innodb_buffer_pool_reads';
"
# Taxa de hit = (read_requests - reads) / read_requests × 100
# Esperado: > 99%
```

---

## Redis

Arquivo: `/etc/redis/default.conf` em obs-redis-01.

```conf
# --- Memória ---
maxmemory            512mb          # ajuste conforme RAM disponível
maxmemory-policy     allkeys-lru    # evicta LRU quando atingir o limite

# --- Persistência AOF ---
appendonly           yes
appendfilename       "appendonly.aof"
appendfsync          everysec       # equilíbrio segurança/performance
no-appendfsync-on-rewrite no
auto-aof-rewrite-percentage 100
auto-aof-rewrite-min-size   64mb

# --- Rede ---
tcp-backlog          511
timeout              0
tcp-keepalive        300

# --- Slow Log ---
slowlog-log-slower-than 10000       # microsegundos — logar queries > 10ms
slowlog-max-len         128

# --- Latência ---
latency-monitor-threshold 100       # milissegundos
```

**Monitoramento:**
```bash
redis-cli -h 192.168.56.216 -a <senha> info memory
redis-cli -h 192.168.56.216 -a <senha> info stats
redis-cli -h 192.168.56.216 -a <senha> slowlog get 10
redis-cli -h 192.168.56.216 -a <senha> latency history
```

---

## Memcached

Arquivo: `/etc/sysconfig/memcached` em obs-memcache-01.

```bash
# Memória alocada — regra: 60% da RAM do nó dedicado ao Memcached
CACHESIZE="4096"        # MB — 4 GB para nó com 8 GB RAM

# Conexões simultâneas
MAXCONN="2048"

# Threads de processamento — 1 por vCPU
MEMCACHED_PARAMS="-l 192.168.56.214 -t 4"
```

**Verificação:**
```bash
echo "stats" | nc 192.168.56.214 11211 | grep -E \
  "limit_maxbytes|bytes|curr_items|evictions|hit_rate"

# evictions > 0 → maxmemory muito baixo, aumentar CACHESIZE
# get_hits / (get_hits + get_misses) → taxa de acerto (esperado > 90%)
```

---

## Apache (Frontends)

Arquivo: `/etc/apache2/httpd.conf` ou `/etc/apache2/conf.d/obs-tuning.conf`
em obs-frontend-01 e obs-frontend-02.

```apache
# --- MPM Event (recomendado para Passenger) ---
<IfModule mpm_event_module>
    StartServers            2
    MinSpareThreads         25
    MaxSpareThreads         75
    ThreadLimit             64
    ThreadsPerChild         25
    MaxRequestWorkers       150
    MaxConnectionsPerChild  1000
</IfModule>

# --- Passenger ---
# Em /etc/apache2/conf.d/passenger.conf
PassengerMaxPoolSize        10       # processos Ruby — cada ~200 MB RAM
PassengerMinInstances       2        # manter sempre 2 quentes
PassengerMaxRequests        1000     # reiniciar worker após N requests (evita memory leak)
PassengerPoolIdleTime       300      # seconds antes de matar worker ocioso

# --- KeepAlive ---
KeepAlive On
KeepAliveTimeout 5
MaxKeepAliveRequests 100

# --- Timeouts ---
Timeout 300
```

**Monitoramento:**
```bash
# Status do Apache
curl -s http://localhost/server-status?auto | grep -E \
  "BusyWorkers|IdleWorkers|ReqPerSec"

# Processos Passenger
passenger-status --show=pool
passenger-memory-stats
```

---

## NGINX (Load Balancer)

Arquivo: `/etc/nginx/nginx.conf` em obs-nginx-01 e obs-nginx-02.

```nginx
# --- Worker Processes ---
worker_processes        auto;           # 1 por vCPU
worker_rlimit_nofile    65535;

events {
    worker_connections  4096;
    use                 epoll;
    multi_accept        on;
}

http {
    # --- Keepalive para upstream ---
    upstream obs_frontend {
        server 192.168.56.212:80 fail_timeout=10s max_fails=3;
        server 192.168.56.213:80 fail_timeout=10s max_fails=3;
        keepalive 32;
    }

    # --- Gzip ---
    gzip              on;
    gzip_types        text/plain text/css application/json
                      application/javascript text/xml application/xml;
    gzip_min_length   1000;
    gzip_comp_level   4;

    # --- Cache de sessões SSL ---
    ssl_session_cache   shared:SSL:50m;
    ssl_session_timeout 1d;
    ssl_session_tickets off;

    # --- Buffers ---
    client_body_buffer_size     128k;
    client_max_body_size        100m;   # uploads de pacotes
    client_header_buffer_size   1k;
    large_client_header_buffers 4 8k;

    # --- Timeouts ---
    client_body_timeout     60s;
    client_header_timeout   60s;
    keepalive_timeout       75s;
    send_timeout            60s;

    # --- Open File Cache ---
    open_file_cache          max=1000 inactive=20s;
    open_file_cache_valid    30s;
    open_file_cache_min_uses 2;
}
```

**Monitoramento:**
```bash
# Status NGINX (requer ngx_http_stub_status_module)
curl -s http://localhost/nginx_status

# Conexões ativas
ss -s | grep estab
```

---

## Sistema Operacional (todos os nós)

```bash
# --- Limites de arquivo ---
cat <<EOF >> /etc/security/limits.conf
obsrun soft nofile 65536
obsrun hard nofile 65536
wwwrun soft nofile 65536
wwwrun hard nofile 65536
mysql  soft nofile 65536
mysql  hard nofile 65536
redis  soft nofile 65536
redis  hard nofile 65536
EOF

# --- Kernel: rede ---
cat <<EOF >> /etc/sysctl.d/99-obs-tuning.conf
# Backlog de conexões
net.core.somaxconn          = 65535
net.ipv4.tcp_max_syn_backlog = 65535

# Buffer de rede
net.core.rmem_max           = 134217728
net.core.wmem_max           = 134217728
net.ipv4.tcp_rmem           = 4096 87380 134217728
net.ipv4.tcp_wmem           = 4096 65536 134217728

# TIME_WAIT
net.ipv4.tcp_tw_reuse        = 1
net.ipv4.tcp_fin_timeout     = 15

# Arquivo máximo por processo
fs.file-max                 = 2097152
EOF

sysctl -p /etc/sysctl.d/99-obs-tuning.conf
```

---

## Referências de Monitoramento Integrado

| Componente | Comando rápido |
|-----------|----------------|
| Galera cluster | `mysql -e "SHOW STATUS LIKE 'wsrep_%';"` |
| Redis | `redis-cli info all` |
| Memcached | `echo stats | nc 192.168.56.214 11211` |
| Apache workers | `apache2ctl status` |
| NGINX upstream | `curl -s http://localhost/nginx_status` |
| Fila OBS jobs | `sudo -u wwwrun RAILS_ENV=production bin/rails runner "puts Delayed::Job.count"` |
| Workers OBS | `curl -sk https://192.168.56.209/worker` |
