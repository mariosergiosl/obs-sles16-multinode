# Fase 5 — obs-nginx-01 (NGINX Load Balancer)

**Host:** `obs-nginx-01` · **IP:** `192.168.56.210` · **OS:** SLES 16 x86_64
**VIP (produção):** `192.168.56.209`

Este nó opera como load balancer HTTP/HTTPS com terminação TLS.
Distribui requisições entre `obs-frontend-01` e `obs-frontend-02`
em modo round-robin com health check passivo.

> **Modo lab:** 1 nó NGINX único, sem keepalived.
> **Modo produção:** 2 nós NGINX + keepalived + VIP `192.168.56.209`.
> Ambos documentados nesta seção.

> **Pré-requisito:** Ambos os frontends respondendo em HTTP.

---

## 1. Registro e Repositórios

```bash
SUSEConnect -r <REGCODE>
zypper ref
```

---

## 2. Instalação

```bash
zypper in nginx

# Para produção HA — instalar também o keepalived
zypper in keepalived
```

---

## 3. Certificado TLS

O NGINX termina TLS aqui. Os frontends recebem HTTP na rede interna.

```bash
mkdir -p /etc/nginx/certs

# Lab — certificado auto-assinado
openssl req -new -x509 -nodes \
  -out /etc/nginx/certs/obs.crt \
  -keyout /etc/nginx/certs/obs.key \
  -days 365 \
  -subj "/CN=obs.sles16.lab"

chmod 640 /etc/nginx/certs/obs.key
chown root:nginx /etc/nginx/certs/obs.key

# SELinux — contexto correto para o NGINX ler o certificado
chcon -R -t cert_t /etc/nginx/certs/
```

> **Produção:** Substitua pelo certificado da CA interna ou pública.

---

## 4. Configuração NGINX — Modo Lab (único nó)

```bash
cat <<'EOF' > /etc/nginx/conf.d/obs-lb.conf
# Upstream — pool de frontends OBS
upstream obs_frontend {
    # Round-robin com health check passivo
    server 192.168.56.212:80 fail_timeout=10s max_fails=3;
    server 192.168.56.213:80 fail_timeout=10s max_fails=3;

    # Keepalive de conexões para os frontends
    keepalive 16;
}

# HTTP — redireciona para HTTPS
server {
    listen 80;
    server_name _;
    return 301 https://$host$request_uri;
}

# HTTPS — proxy para frontends
server {
    listen 443 ssl;
    server_name obs.sles16.lab;

    # TLS
    ssl_certificate     /etc/nginx/certs/obs.crt;
    ssl_certificate_key /etc/nginx/certs/obs.key;
    ssl_protocols       TLSv1.2 TLSv1.3;
    ssl_ciphers         HIGH:!aNULL:!MD5;
    ssl_session_cache   shared:SSL:10m;
    ssl_session_timeout 10m;

    # Headers de segurança
    add_header Strict-Transport-Security "max-age=31536000" always;
    add_header X-Frame-Options SAMEORIGIN always;
    add_header X-Content-Type-Options nosniff always;

    # Proxy para os frontends
    location / {
        proxy_pass         http://obs_frontend;
        proxy_http_version 1.1;
        proxy_set_header   Connection        "";
        proxy_set_header   Host              $host;
        proxy_set_header   X-Real-IP         $remote_addr;
        proxy_set_header   X-Forwarded-For   $proxy_add_x_forwarded_for;
        proxy_set_header   X-Forwarded-Proto $scheme;

        # Timeouts
        proxy_connect_timeout  10s;
        proxy_send_timeout     60s;
        proxy_read_timeout     60s;

        # Buffer
        proxy_buffer_size          16k;
        proxy_buffers              4 64k;
        proxy_busy_buffers_size    128k;
    }
}
EOF
```

> Veja o arquivo versionado em [`configs/nginx/obs-lb.conf`](../../configs/nginx/obs-lb.conf).

---

## 5. Configuração keepalived — Modo Produção (2 nós)

### obs-nginx-01 (nó ativo — MASTER)

```bash
cat <<'EOF' > /etc/keepalived/keepalived.conf
global_defs {
    router_id obs-nginx-01
    script_user root
    enable_script_security
}

# Script de health check do NGINX local
vrrp_script check_nginx {
    script "/bin/systemctl is-active nginx"
    interval 2
    weight   -20
    fall     2
    rise     2
}

vrrp_instance OBS_VIP {
    state            MASTER
    interface        eth0        # ajuste para sua interface de rede
    virtual_router_id 51
    priority         110         # MASTER tem prioridade maior
    advert_int       1
    authentication {
        auth_type PASS
        auth_pass <senha-vrrp>   # mesma em ambos os nós
    }
    virtual_ipaddress {
        192.168.56.209/24        # VIP compartilhado
    }
    track_script {
        check_nginx
    }
}
EOF
```

### obs-nginx-02 (nó passivo — BACKUP)

O arquivo é idêntico com duas diferenças:

```bash
# Em obs-nginx-02:
# state  BACKUP   (em vez de MASTER)
# priority 100    (em vez de 110)
```

Ver [`09-obs-nginx-02.md`](09-obs-nginx-02.md) para o arquivo completo.

> Veja o arquivo versionado em [`configs/nginx/keepalived.conf`](../../configs/nginx/keepalived.conf).

---

## 6. SELinux — NGINX

```bash
# Permitir NGINX fazer proxy para os frontends
setsebool -P httpd_can_network_connect 1
setsebool -P httpd_can_network_relay   1

# Porta 443 já está mapeada por padrão
# Verificar:
semanage port -l | grep "^http_port_t"
```

---

## 7. Inicialização

```bash
# Validar configuração
nginx -t

# Iniciar NGINX
systemctl enable --now nginx.service

# Modo produção — iniciar keepalived
systemctl enable --now keepalived.service

# Verificar VIP (só em produção)
ip addr show | grep 192.168.56.209
```

---

## 8. Firewall

```bash
firewall-cmd --permanent --add-service=http
firewall-cmd --permanent --add-service=https

# VRRP para keepalived (apenas produção)
firewall-cmd --permanent --add-protocol=vrrp

firewall-cmd --reload
```

---

## 9. Verificação

```bash
# Teste de load balancing — verificar que alterna entre frontends
for i in $(seq 1 6); do
  curl -sk https://192.168.56.210/ -o /dev/null -w "%{http_code}\n"
done
# Deve retornar 200 ou 302 consistentemente

# Log de acesso NGINX
tail -f /var/log/nginx/access.log

# Status do VIP (produção)
ip addr show | grep 192.168.56.209

# Status keepalived (produção)
systemctl status keepalived.service
journalctl -u keepalived --since "1 hour ago"
```

---

## Como Funciona o Failover (Produção)

```
Operação normal:
  Clientes → VIP 192.168.56.209 → obs-nginx-01 (MASTER, priority 110)
                                         │
                                    round-robin
                                   ┌──────┴──────┐
                           frontend-01      frontend-02

Falha do obs-nginx-01:
  keepalived em obs-nginx-02 detecta ausência de anúncios VRRP (< 3s)
  obs-nginx-02 assume o VIP 192.168.56.209 (priority 100 → MASTER)
  Clientes → VIP 192.168.56.209 → obs-nginx-02 (novo MASTER)

Recuperação do obs-nginx-01:
  obs-nginx-01 volta com priority 110 > 100
  Preempção automática: obs-nginx-01 retoma o VIP
  obs-nginx-02 volta para BACKUP
```

---

## No Single-Node (obs-sles16)

No single-node não existe load balancer — clientes acessam
o Apache diretamente. Toda esta fase é específica do multi-node.
