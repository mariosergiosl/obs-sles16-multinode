# Fase 4 — obs-frontend-02 (Apache + Passenger + Rails API)

**Host:** `obs-frontend-02` · **IP:** `192.168.56.213` · **OS:** SLES 16 x86_64

> **Pré-requisito:** `obs-frontend-01` operacional e respondendo em `http://192.168.56.212/`.

O segundo frontend é idêntico ao primeiro, com duas diferenças:
- **Não aplica** `rake db:setup` — o schema já existe no Galera
- Usa o mesmo Memcached (`192.168.56.214`) para compartilhar sessões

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
zypper in obs-api memcached
```

---

## 3. Configuração do database.yml

```bash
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
EOF
```

> **Não execute** `rake db:setup` neste nó — o banco já foi provisionado
> pelo frontend-01 e está replicado via Galera.

---

## 4. Política SELinux

```bash
bash scripts/apply-selinux-policy.sh
```

---

## 5. BSConfig.local.pm

```bash
cat <<EOF > /usr/lib/obs/server/BSConfig.local.pm
package BSConfig;

\$redisserver = 'redis://:<senha-redis>@192.168.56.216:6379';
our \$srcserver  = 'http://192.168.56.215:5252';
our \$reposerver = 'http://192.168.56.215:5352';

1;
EOF

chown obsrun:obsrun /usr/lib/obs/server/BSConfig.local.pm
chmod 644 /usr/lib/obs/server/BSConfig.local.pm
```

---

## 6. Apache + Passenger

Idêntico ao frontend-01:

```bash
a2enmod ssl headers rewrite proxy proxy_http passenger
cp configs/apache/passenger.conf /etc/apache2/conf.d/passenger.conf
mv /etc/apache2/vhosts.d/obs.conf.template /etc/apache2/vhosts.d/obs.conf
sed -i 's/.*XForward.*/#&/' /etc/apache2/vhosts.d/obs.conf
sed -i 's/.*PassengerPreStart.*/#&/' /etc/apache2/vhosts.d/obs.conf
sed -i 's|DocumentRoot .*|DocumentRoot /srv/www/obs/api/public|g' \
  /etc/apache2/vhosts.d/obs.conf
chown -R wwwrun:www /srv/www/obs/api
sed -i 's/APACHE_SERVER_FLAGS="SSL"/APACHE_SERVER_FLAGS=""/' \
  /etc/sysconfig/apache2
```

---

## 7. Memcached para Sessões Rails

```bash
cat <<EOF >> /srv/www/obs/api/config/environments/production.rb
  config.cache_store = :mem_cache_store, "192.168.56.214:11211",
    { namespace: "obs_sessions", expires_in: 1.day }
EOF
```

---

## 8. Inicialização

```bash
systemctl enable --now apache2.service
systemctl enable --now obs-api-support.target
```

---

## 9. Firewall

```bash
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

## 10. Verificação do Pool de Sessão

Teste que ambos os frontends compartilham sessões corretamente:

```bash
# Verificar que frontend-02 vê as mesmas sessões do frontend-01
# Fazer login via frontend-01 (http://192.168.56.212) e verificar
# se a sessão persiste ao acessar frontend-02 (http://192.168.56.213)

# Verificar Memcached compartilhado
echo "stats items" | nc 192.168.56.214 11211 | head -5
# Deve mostrar items com namespace obs_sessions

# Log de produção
tail -f /srv/www/obs/api/log/production.log
```

> **Próximo passo:** [`08-obs-nginx-01.md`](../fase5-lb/08-obs-nginx-01.md)
> — configurar o NGINX como load balancer.
