# Fase 1 — obs-db-02 (MariaDB Galera — Nó Secundário)

**Host:** `obs-db-02` · **IP:** `192.168.56.218` · **OS:** SLES 16 x86_64

> **Pré-requisito:** `obs-db-01` deve estar rodando com `wsrep_cluster_status = Primary`.
> Verifique antes de prosseguir:
> ```bash
> # Em obs-db-01
> mysql -u root -p -e "SHOW STATUS LIKE 'wsrep_cluster_status';"
> ```

---

## 1. Registro e Repositórios

```bash
SUSEConnect -r <REGCODE>
SUSEConnect -p PackageHub/16.0/x86_64
zypper ref
```

---

## 2. Instalação do MariaDB

```bash
zypper in mariadb mariadb-galera mariadb-client
```

---

## 3. Configuração do Galera — Nó Secundário

```bash
cat <<EOF > /etc/my.cnf.d/galera.cnf
[mysqld]

# --- Galera Provider ---
wsrep_on                = ON
wsrep_provider          = /usr/lib64/galera/libgalera_smm.so

# --- Cluster identity (idêntico ao db-01) ---
wsrep_cluster_name      = obs_galera_cluster
wsrep_cluster_address   = gcomm://192.168.56.217,192.168.56.218

# --- Node identity (único por nó) ---
wsrep_node_name         = obs-db-02
wsrep_node_address      = 192.168.56.218

# --- Replicação ---
wsrep_sst_method        = mariabackup
binlog_format           = ROW
default_storage_engine  = InnoDB
innodb_autoinc_lock_mode = 2

# --- Performance ---
innodb_buffer_pool_size = 1G
innodb_log_file_size    = 256M
innodb_flush_log_at_trx_commit = 2
sync_binlog             = 0

# --- Segurança ---
bind-address            = 192.168.56.218
EOF
```

> Veja o arquivo versionado em [`configs/mariadb/galera-db02.cnf`](../../configs/mariadb/galera-db02.cnf).

---

## 4. Join ao Cluster

No segundo nó **não** use `galera_new_cluster`. O `systemctl start mariadb`
detecta o `wsrep_cluster_address` e automaticamente se conecta ao db-01
para receber a sincronização SST (State Snapshot Transfer).

```bash
# Habilitar e iniciar — o nó se une automaticamente
systemctl enable --now mariadb
```

Durante o join, o db-02 recebe uma cópia completa do banco via `mariabackup`.
O processo pode levar alguns minutos dependendo do tamanho do banco.
Acompanhe em tempo real:

```bash
# Em obs-db-02 — acompanhar o SST
journalctl -fu mariadb

# Em obs-db-01 — confirmar que o donor está transferindo
mysql -u root -p -e "SHOW STATUS LIKE 'wsrep_local_state_comment';"
# Durante SST em db-01: Donor/Desynced (temporário, volta para Synced)
```

---

## 5. Verificação do Cluster

Execute em qualquer um dos nós após o join:

```bash
mysql -u root -p -e "SHOW STATUS LIKE 'wsrep_%';" | grep -E \
  'wsrep_cluster_size|wsrep_cluster_status|wsrep_local_state_comment|wsrep_connected|wsrep_ready'
```

**Saída esperada (em ambos os nós):**
```
wsrep_cluster_size          | 2
wsrep_cluster_status        | Primary
wsrep_local_state_comment   | Synced
wsrep_connected             | ON
wsrep_ready                 | ON
```

Teste de replicação:

```bash
# Em obs-db-01 — criar tabela de teste
mysql -u root -p -e "
  USE api_production;
  CREATE TABLE galera_test (id INT PRIMARY KEY, val VARCHAR(32));
  INSERT INTO galera_test VALUES (1, 'from-db-01');
"

# Em obs-db-02 — verificar replicação
mysql -u root -p -e "SELECT * FROM api_production.galera_test;"
# Deve retornar: 1 | from-db-01

# Limpar tabela de teste
mysql -u root -p -e "DROP TABLE api_production.galera_test;"
```

---

## 6. Firewall

```bash
# Porta MariaDB — mesmas origens que db-01
for ip in 192.168.56.212 192.168.56.213 192.168.56.215; do
  firewall-cmd --permanent --add-rich-rule="
    rule family=\"ipv4\"
    source address=\"${ip}/32\"
    port protocol=\"tcp\" port=\"3306\" accept"
done

# Portas Galera — comunicação com db-01 e árbitro
for ip in 192.168.56.217 192.168.56.215; do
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

## 7. Procedimento de Reinicialização do Cluster

> Esta seção é crítica. Leia antes de qualquer manutenção.

**Reinicialização normal (um nó de cada vez):**
```bash
# O nó que reiniciar se junta automaticamente ao cluster
systemctl restart mariadb
```

**Reinicialização total (ambos os nós caíram):**
```bash
# 1. Identificar qual nó tem o maior seqno (último a escrever)
# Em cada nó, verificar o arquivo grastate.dat:
cat /var/lib/mysql/grastate.dat
# Procure por: seqno: <número>
# O nó com maior seqno deve ser o bootstrap

# 2. No nó com maior seqno:
galera_new_cluster

# 3. No outro nó — após db-01 estar Synced:
systemctl start mariadb
```

> **Script automatizado:** Ver [`scripts/galera-bootstrap.sh`](../../scripts/galera-bootstrap.sh).

---

## No Single-Node (obs-sles16)

No single-node não existe segundo nó de banco.
Todo o conteúdo desta seção é específico do multi-node.
