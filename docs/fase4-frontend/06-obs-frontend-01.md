# Fase 4 — obs-frontend-01 (Apache + Passenger + Rails API)

**Host:** `obs-frontend-01` · **IP:** `192.168.56.212` · **OS:** SLES 16 x86_64

> **Pré-requisitos:**
> - Fase 1: Galera com `wsrep_cluster_size = 3` (incluindo garbd)
> - Fase 2: Redis e Memcached respondendo
> - Fase 3: Backend com srcserver e repserver em escuta nas portas 5252/5352

---

## 1. Registro e Repositórios

```bash
SUSEConnect -r <REGCODE>
SUSEConnect -p PackageHub/16.0/x86_64

zypper ar -f \
  https://download.opensuse.org/repositories/OBS:/Server:/Unstable/16.0/ \
  OBS-Server-Unstable

zypper ref
```

---

## 2. Instalação

```bash
# Frontend OBS — sem obs-server e obs-worker (esses ficam no backend)
zypper in obs-api memcached
```

> **Atenção:** Instale apenas `obs-api` neste nó.
> Os pacotes `obs-server` e `obs-worker` ficam exclusivamente em `obs-backend-01`.

---

## 3. Provisionamento do Banco de Dados

O schema Rails deve ser aplicado **apenas no primeiro frontend**.
O Galera replica automaticamente para o db-02.

```bash
# Configurar credenciais de acesso ao banco
cat <<EOF > /srv/www/obs/api/config/database.yml
production:
  adapter: mysql2
  encoding: utf8mb4
  database: api_production
  username: obs
  password: <senha-obs>
  host: 192.168.56.217
  port: 3306
  pool: 10
  timeout: 5000
  # Failover manual: se db-01 cair, trocar para 192.168.56.218
EOF

# Aplicar schema
cd /srv/www/obs/api && RAILS_ENV=production /usr/bin/rake db:setup
```

---

## 4. Política SELinux

```bash
bash scripts/apply-selinux-policy.sh
```

Este script aplica `obs-apache.te`, configura booleans, porta 82,
contexto `cert_t` e `bin_t`. Ver [`selinux.md`](../selinux.md).

---

## 5. BSConfig.local.pm

```bash
cat <<EOF > /usr/lib/obs/server/BSConfig.local.pm
package BSConfig;

# Redis — nó dedicado com autenticacao
\$redisserver = 'redis://:<senha-redis>@192.168.56.216:6379';

# Backend OBS
our \$srcserver  = 'http://192.168.56.215:5252';
our \$reposerver = 'http://192.168.56.215:5352';

1;
EOF

chown obsrun:obsrun /usr/lib/obs/server/BSConfig.local.pm
chmod 644 /usr/lib/obs/server/BSConfig.local.pm
```

---

## 6. Configuração do Apache + Passenger

```bash
# Módulos
a2enmod ssl headers rewrite proxy proxy_http passenger

# Declaração do Passenger
cp configs/apache/passenger.conf /etc/apache2/conf.d/passenger.conf

# VirtualHost
mv /etc/apache2/vhosts.d/obs.conf.template /etc/apache2/vhosts.d/obs.conf

# Ajustes no VirtualHost
sed -i 's/.*XForward.*/#&/' /etc/apache2/vhosts.d/obs.conf
sed -i 's/.*PassengerPreStart.*/#&/' /etc/apache2/vhosts.d/obs.conf
sed -i 's|DocumentRoot .*|DocumentRoot /srv/www/obs/api/public|g' \
  /etc/apache2/vhosts.d/obs.conf

# Permissões
chown -R wwwrun:www /srv/www/obs/api
```

---

## 7. Certificado TLS

Em multi-node, o TLS termina no NGINX. O Apache nos frontends
pode operar em HTTP puro (apenas entre NGINX e Apache, na rede interna)
ou com TLS interno. Para simplicidade, esta documentação usa
HTTP interno com NGINX terminando o TLS externamente.

```bash
# Configurar Apache para escutar apenas em HTTP internamente
sed -i 's/APACHE_SERVER_FLAGS="SSL"/APACHE_SERVER_FLAGS=""/' \
  /etc/sysconfig/apache2
```

> **Produção com TLS end-to-end:** Gere certificado para o frontend e configure
> o NGINX com `proxy_ssl_verify off` (certificado interno auto-assinado) ou
> com a CA interna configurada.

---

## 8. Configuração do Memcached para Sessões Rails

```bash
# Apontar Rails para o Memcached dedicado
cat <<EOF >> /srv/www/obs/api/config/environments/production.rb
  config.cache_store = :mem_cache_store, "192.168.56.214:11211",
    { namespace: "obs_sessions", expires_in: 1.day }
EOF
```

---

## 9. Inicialização

```bash
systemctl enable --now apache2.service
systemctl enable --now obs-api-support.target
```

---

## 10. Firewall

```bash
# HTTP e HTTPS — apenas dos load balancers
for ip in 192.168.56.210 192.168.56.211; do
  firewall-cmd --permanent --add-rich-rule="
    rule family=\"ipv4\"
    source address=\"${ip}/32\"
    port protocol=\"tcp\" port=\"443\" accept"
  firewall-cmd --permanent --add-rich-rule="
    rule family=\"ipv4\"
    source address=\"${ip}/32\"
    port protocol=\"tcp\" port=\"80\" accept"
done

firewall-cmd --reload
```

---

## 11. Verificação

```bash
# Serviços
systemctl status apache2.service obs-api-support.target

# Teste local (HTTP interno)
curl -I http://192.168.56.212/

# Log de produção
tail -f /srv/www/obs/api/log/production.log

# Verificar conexão com Memcached
echo "stats" | nc 192.168.56.214 11211 | grep "curr_connections"

# Verificar conexão com Redis
redis-cli -h 192.168.56.216 -a <senha-redis> ping
```

> **Próximo passo:** [`07-obs-frontend-02.md`](07-obs-frontend-02.md)
> — instalar o segundo frontend e unir ao pool de sessão.
