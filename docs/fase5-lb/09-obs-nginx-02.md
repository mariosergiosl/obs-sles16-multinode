# Fase 5 — obs-nginx-02 (NGINX Passivo + keepalived)

**Host:** `obs-nginx-02` · **IP:** `192.168.56.211` · **OS:** SLES 16 x86_64

> **Modo lab:** Este nó **não é necessário**. O lab opera com obs-nginx-01 único.
> Esta documentação cobre apenas o modo produção com HA.

> **Pré-requisito:** `obs-nginx-01` operacional com keepalived configurado e VIP ativo.

---

## 1. Instalação

```bash
SUSEConnect -r <REGCODE>
zypper ref
zypper in nginx keepalived
```

---

## 2. Certificado TLS

Copie o mesmo certificado do obs-nginx-01 ou gere um novo com o mesmo CN.
Em produção, ambos os nós devem usar o mesmo certificado (wildcard ou SAN).

```bash
mkdir -p /etc/nginx/certs

# Copiar de obs-nginx-01 (via scp ou NFS)
scp root@192.168.56.210:/etc/nginx/certs/* /etc/nginx/certs/

chmod 640 /etc/nginx/certs/obs.key
chown root:nginx /etc/nginx/certs/obs.key
chcon -R -t cert_t /etc/nginx/certs/
```

---

## 3. Configuração NGINX

Idêntica ao obs-nginx-01:

```bash
cp configs/nginx/obs-lb.conf /etc/nginx/conf.d/obs-lb.conf
```

---

## 4. Configuração keepalived — Nó BACKUP

```bash
cat <<'EOF' > /etc/keepalived/keepalived.conf
global_defs {
    router_id obs-nginx-02
    script_user root
    enable_script_security
}

vrrp_script check_nginx {
    script "/bin/systemctl is-active nginx"
    interval 2
    weight   -20
    fall     2
    rise     2
}

vrrp_instance OBS_VIP {
    state            BACKUP          # diferente do obs-nginx-01
    interface        eth0
    virtual_router_id 51             # identico ao obs-nginx-01
    priority         100             # menor que obs-nginx-01 (110)
    advert_int       1
    authentication {
        auth_type PASS
        auth_pass <senha-vrrp>       # identica ao obs-nginx-01
    }
    virtual_ipaddress {
        192.168.56.209/24
    }
    track_script {
        check_nginx
    }
}
EOF
```

> Veja o arquivo versionado em [`configs/nginx/keepalived-backup.conf`](../../configs/nginx/keepalived-backup.conf).

---

## 5. SELinux

```bash
setsebool -P httpd_can_network_connect 1
setsebool -P httpd_can_network_relay   1
```

---

## 6. Inicialização

```bash
nginx -t
systemctl enable --now nginx.service
systemctl enable --now keepalived.service
```

---

## 7. Firewall

```bash
firewall-cmd --permanent --add-service=http
firewall-cmd --permanent --add-service=https
firewall-cmd --permanent --add-protocol=vrrp
firewall-cmd --reload
```

---

## 8. Verificação do HA

```bash
# Verificar que o VIP está no obs-nginx-01 (MASTER)
# Em obs-nginx-02 — não deve ter o VIP
ip addr show | grep 192.168.56.209
# Saída esperada: vazia (VIP está no obs-nginx-01)

# Status keepalived
systemctl status keepalived.service
journalctl -u keepalived --since "5 minutes ago"

# Simular failover — derrubar NGINX no obs-nginx-01
# Em obs-nginx-01:
#   systemctl stop nginx
# Em obs-nginx-02 — verificar que o VIP foi assumido:
#   ip addr show | grep 192.168.56.209
# Deve aparecer em obs-nginx-02 dentro de ~3 segundos

# Restaurar
# Em obs-nginx-01:
#   systemctl start nginx
# VIP retorna automaticamente para obs-nginx-01 (preempção)
```

---

## Tempo de Failover

| Evento | Tempo aproximado |
|--------|-----------------|
| NGINX cai em obs-nginx-01 | 0s |
| keepalived detecta (check_script) | 2-4s |
| obs-nginx-02 assume VIP | < 1s após detecção |
| **Total downtime** | **~3-5 segundos** |
| obs-nginx-01 volta | 0s |
| Preempção automática | < 2s |
| **Total para retorno** | **< 2 segundos** |
