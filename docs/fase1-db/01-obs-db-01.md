# Fase 1 — obs-db-01 (MariaDB Galera — Nó Primário)

**Host:** `obs-db-01` · **IP:** `192.168.56.217` · **OS:** SLES 16 x86_64

Este é o primeiro nó a ser instalado. Ele inicializa o cluster Galera
e permanece como referência de bootstrap em caso de reinicialização total.

> **Pré-requisito:** DNS propagado — `obs-db-01` deve resolver para `192.168.56.217`
> via servidor DNS em `192.168.56.200`.

---

## 1. Registro e Repositórios

```bash
# Registrar no SCC
SUSEConnect -r <REGCODE>

# Verificar produto base
SUSEConnect --status

# Ativar Package Hub (necessário para dependências)
SUSEConnect -p PackageHub/16.0/x86_64

zypper ref
```

---

## 2. Instalação do MariaDB

```bash
zypper in mariadb mariadb-galera mariadb-client
```

O pacote `mariadb-galera` inclui o provider Galera 4 integrado.

---

## 3. Configuração do Galera — Nó Primário

Crie o arquivo de configuração Galera para este nó:

```bash
cat <<EOF > /etc/my.cnf.d/galera.cnf
[mysqld]

# --- Galera Provider ---
wsrep_on                = ON
wsrep_provider          = /usr/lib64/galera/libgalera_smm.so

# --- Cluster identity ---
wsrep_cluster_name      = obs_galera_cluster
wsrep_cluster_address   = gcomm://192.168.56.217,192.168.56.218

# --- Node identity ---
wsrep_node_name         = obs-db-01
wsrep_node_address      = 192.168.56.217

# --- Replication ---
wsrep_sst_method        = mariabackup
binlog_format           = ROW
default_storage_engine  = InnoDB
innodb_autoinc_lock_mode = 2

# --- Performance (ajuste conforme RAM disponível) ---
# Ver: docs/tuning.md — seção MariaDB
innodb_buffer_pool_size = 1G
innodb_log_file_size    = 256M
innodb_flush_log_at_trx_commit = 2
sync_binlog             = 0

# --- Segurança ---
bind-address            = 192.168.56.217
EOF
```

> Veja o arquivo versionado em [`configs/mariadb/galera-db01.cnf`](../../configs/mariadb/galera-db01.cnf).

---

## 4. Bootstrap do Cluster (primeira inicialização)

> **ATENÇÃO:** `galera_new_cluster` só deve ser executado **uma vez**, no primeiro nó,
> na primeira inicialização. Em reinicializações normais use `systemctl start mariadb`.
> Executar em ambos os nós simultaneamente corrompe o cluster.

```bash
# Inicializar o cluster — apenas obs-db-01, apenas uma vez
galera_new_cluster

# Verificar se o nó iniciou como primário
systemctl status mariadb

# Confirmar status do cluster (deve mostrar cluster_size=1)
mysql -u root -e "SHOW STATUS LIKE 'wsrep_cluster_size';"
mysql -u root -e "SHOW STATUS LIKE 'wsrep_local_state_comment';"
# wsrep_local_state_comment deve ser: Synced
```

Habilitar inicialização automática:

```bash
systemctl enable mariadb
```

---

## 5. Segurança Inicial

```bash
# Executar hardening do MariaDB
mysql_secure_installation
# Responda:
#   Set root password? Yes → <senha-forte>
#   Remove anonymous users? Yes
#   Disallow root login remotely? Yes
#   Remove test database? Yes
#   Reload privilege tables? Yes
```

---

## 6. Criação do Banco e Usuários OBS

```bash
mysql -u root -p -e "
  CREATE DATABASE api_production
    CHARACTER SET utf8mb4
    COLLATE utf8mb4_unicode_ci;

  -- Usuário da API OBS (acesso dos frontends)
  CREATE USER 'obs'@'192.168.56.212' IDENTIFIED BY '<senha-obs>';
  CREATE USER 'obs'@'192.168.56.213' IDENTIFIED BY '<senha-obs>';
  GRANT ALL PRIVILEGES ON api_production.* TO 'obs'@'192.168.56.212';
  GRANT ALL PRIVILEGES ON api_production.* TO 'obs'@'192.168.56.213';

  -- Usuário de replicação SST para Galera
  CREATE USER 'mariabackup'@'localhost' IDENTIFIED BY '<senha-backup>';
  GRANT RELOAD, PROCESS, LOCK TABLES, REPLICATION CLIENT
    ON *.* TO 'mariabackup'@'localhost';

  FLUSH PRIVILEGES;
"
```

> **Produção:** Gere senhas com `openssl rand -base64 32` e armazene no vault.

---

## 7. Firewall

```bash
# Porta MariaDB — apenas para nós OBS
firewall-cmd --permanent --add-rich-rule='
  rule family="ipv4"
  source address="192.168.56.212/32"
  port protocol="tcp" port="3306" accept'

firewall-cmd --permanent --add-rich-rule='
  rule family="ipv4"
  source address="192.168.56.213/32"
  port protocol="tcp" port="3306" accept'

firewall-cmd --permanent --add-rich-rule='
  rule family="ipv4"
  source address="192.168.56.215/32"
  port protocol="tcp" port="3306" accept'

# Portas Galera — apenas entre nós DB e árbitro
for ip in 192.168.56.218 192.168.56.215; do
  for port in 4567 4568 4444; do
    firewall-cmd --permanent --add-rich-rule="
      rule family=\"ipv4\"
      source address=\"${ip}/32\"
      port protocol=\"tcp\" port=\"${port}\" accept"
  done
done

firewall-cmd --reload
```

---

## 8. Verificação do Nó

```bash
# Status do serviço
systemctl status mariadb

# Variáveis de cluster (cluster_size deve ser 1 agora, 2 após db-02 entrar)
mysql -u root -p -e "SHOW STATUS LIKE 'wsrep_%';" | grep -E \
  'wsrep_cluster_size|wsrep_cluster_status|wsrep_local_state_comment|wsrep_connected'

# Saída esperada após bootstrap:
# wsrep_cluster_size          | 1
# wsrep_cluster_status        | Primary
# wsrep_local_state_comment   | Synced
# wsrep_connected             | ON
```

> **Próximo passo:** [`02-obs-db-02.md`](02-obs-db-02.md) — instalar o segundo nó e uni-lo ao cluster.

---

## No Single-Node (obs-sles16)

No single-node, o MariaDB opera em `localhost` sem Galera.
A diferença principal aqui é a configuração `wsrep_*` e a
criação de usuários com acesso por IP dos frontends em vez de `localhost`.
Ver comparativo em [00-architecture.md](../00-architecture.md).
