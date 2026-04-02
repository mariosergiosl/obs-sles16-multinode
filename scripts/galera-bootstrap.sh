#!/bin/bash
#===============================================================================
#
# FILE: galera-bootstrap.sh
#
# USAGE: galera-bootstrap.sh [--check | --bootstrap | --join]
#
# DESCRIPTION: Auxilia na inicializacao e recuperacao do cluster Galera
#              para o banco de dados OBS multi-node.
#
#              Modos de operacao:
#                --check     Exibe status atual de ambos os nos
#                --bootstrap Inicializa o cluster a partir do no com
#                            maior seqno (recuperacao de queda total)
#                --join      Inicia o MariaDB em modo join (no secundario)
#
# OPTIONS:
#    -h, --help      Display this help message
#    -v, --version   Display script version
#    --check         Verificar status do cluster
#    --bootstrap     Bootstrap de recuperacao (queda total do cluster)
#    --join          Iniciar no secundario em modo join
#
# REQUIREMENTS: mysql, systemctl, ssh
#
# BUGS: ---
#
# NOTES: Execute APENAS em obs-db-01 ou obs-db-02.
#        Para bootstrap inicial (primeira vez), use apenas galera_new_cluster
#        em obs-db-01 e systemctl start mariadb em obs-db-02.
#        Este script e para recuperacao de quedas totais.
#        Ver: docs/fase1-db/01-obs-db-01.md
#
# AUTHOR:
#    Mario Luz (ml), mario.mssl[at]gmail.com
#
# COMPANY: ---
#
# VERSION: 1.0
# CREATED: 2026-04-02
# REVISION: ---
#
#===============================================================================

set -e

SCRIPT_VERSION="1.0"

# --- CONFIG ---
DB_NODE1="192.168.56.217"
DB_NODE2="192.168.56.218"
GRASTATE="/var/lib/mysql/grastate.dat"

# --- COLORS ---
GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m'

# ------------------------------------------------------------------------------
# NAME: show_help
# DESCRIPTION: Exibe instrucoes de uso e opcoes disponiveis.
# PARAMETER: None
# ------------------------------------------------------------------------------
show_help() {
    cat << EOF
Usage: $0 [OPTIONS]

Auxilia na inicializacao e recuperacao do cluster Galera para OBS.

OPTIONS:
  -h, --help      Display this help message
  -v, --version   Display script version
  --check         Verificar status atual do cluster Galera
  --bootstrap     Bootstrap de recuperacao (queda total dos dois nos)
  --join          Iniciar este no em modo join (secundario)

Examples:
  $0 --check
  $0 --bootstrap   # apenas apos identificar o no com maior seqno
  $0 --join        # no secundario, apos o primario estar Synced
EOF
}

# ------------------------------------------------------------------------------
# NAME: show_version
# DESCRIPTION: Exibe a versao atual do script.
# PARAMETER: None
# ------------------------------------------------------------------------------
show_version() {
    echo "$0 version $SCRIPT_VERSION"
}

# ------------------------------------------------------------------------------
# NAME: check_cluster
# DESCRIPTION: Exibe status atual do cluster Galera neste no.
#              Conecta via mysql e exibe variaveis wsrep_*.
# PARAMETER: None
# ------------------------------------------------------------------------------
check_cluster() {
    echo "----------------------------------------------------------------"
    echo ">>> STATUS DO CLUSTER GALERA"
    echo "----------------------------------------------------------------"
    echo

    echo "--- Node local: $(hostname) ---"
    if systemctl is-active --quiet mariadb; then
        echo -e "  ${GREEN}[OK]${NC}   mariadb.service ativo"
        mysql -u root -p -e "
            SELECT VARIABLE_NAME, VARIABLE_VALUE
            FROM information_schema.GLOBAL_STATUS
            WHERE VARIABLE_NAME IN (
                'wsrep_cluster_size',
                'wsrep_cluster_status',
                'wsrep_local_state_comment',
                'wsrep_connected',
                'wsrep_ready'
            );" 2>/dev/null || echo -e "  ${RED}[FAIL]${NC} Nao foi possivel conectar ao MariaDB"
    else
        echo -e "  ${RED}[FAIL]${NC}   mariadb.service INATIVO"
        echo
        echo "  Seqno local (grastate.dat):"
        grep "seqno" "${GRASTATE}" 2>/dev/null || echo "  grastate.dat nao encontrado"
    fi

    echo
    echo "  Para verificar o outro no, execute manualmente:"
    echo "  ssh root@${DB_NODE2} 'grep seqno /var/lib/mysql/grastate.dat'"
}

# ------------------------------------------------------------------------------
# NAME: do_bootstrap
# DESCRIPTION: Executa o bootstrap do cluster Galera neste no.
#              Deve ser executado APENAS no no com maior seqno apos
#              queda total de ambos os nos.
# PARAMETER: None
# ------------------------------------------------------------------------------
do_bootstrap() {
    echo "----------------------------------------------------------------"
    echo ">>> BOOTSTRAP DO CLUSTER GALERA"
    echo "----------------------------------------------------------------"
    echo
    echo -e "  ${YELLOW}[AVISO]${NC} Este comando so deve ser executado:"
    echo "    1. Apos queda total de ambos os nos DB"
    echo "    2. APENAS no no com maior seqno em grastate.dat"
    echo "    3. NUNCA em ambos os nos simultaneamente"
    echo
    echo "  Seqno neste no:"
    grep "seqno" "${GRASTATE}" 2>/dev/null || echo "  grastate.dat nao encontrado"
    echo

    read -r -p "  Confirmar bootstrap neste no? (yes/no): " confirm
    if [[ "${confirm}" != "yes" ]]; then
        echo "  Bootstrap cancelado."
        exit 0
    fi

    echo
    echo "  Iniciando cluster..."
    galera_new_cluster

    echo
    echo "  Aguardando MariaDB iniciar..."
    sleep 5

    echo
    echo "  Status apos bootstrap:"
    mysql -u root -p -e "SHOW STATUS LIKE 'wsrep_cluster_size';"
    mysql -u root -p -e "SHOW STATUS LIKE 'wsrep_local_state_comment';"

    echo
    echo -e "  ${GREEN}Bootstrap concluido.${NC}"
    echo "  Agora inicie o segundo no com: systemctl start mariadb"
}

# ------------------------------------------------------------------------------
# NAME: do_join
# DESCRIPTION: Inicia o MariaDB neste no em modo join (secundario).
#              O no se conecta ao cluster ja inicializado e recebe SST.
# PARAMETER: None
# ------------------------------------------------------------------------------
do_join() {
    echo "----------------------------------------------------------------"
    echo ">>> JOIN AO CLUSTER GALERA"
    echo "----------------------------------------------------------------"
    echo

    echo "  Iniciando MariaDB em modo join..."
    systemctl start mariadb

    echo
    echo "  Acompanhe o SST (State Snapshot Transfer):"
    echo "    journalctl -fu mariadb"
    echo
    echo "  Verificar status apos sincronizacao:"
    echo "    mysql -u root -p -e \"SHOW STATUS LIKE 'wsrep_local_state_comment';\""
    echo "  Esperado: Synced"
}

# ------------------------------------------------------------------------------
# Argument Parsing
# ------------------------------------------------------------------------------
if [[ $# -eq 0 ]]; then
    show_help
    exit 0
fi

while [[ $# -gt 0 ]]; do
    case $1 in
        -h|--help)
            show_help
            exit 0
            ;;
        -v|--version)
            show_version
            exit 0
            ;;
        --check)
            check_cluster
            exit 0
            ;;
        --bootstrap)
            do_bootstrap
            exit 0
            ;;
        --join)
            do_join
            exit 0
            ;;
        *)
            echo "Opcao desconhecida: $1"
            show_help
            exit 1
            ;;
    esac
done

# ------------------------------------------------------------------------------
# GRAND FINALE
# ------------------------------------------------------------------------------
echo "================================================================"
echo "   GRAND FINALE: Operacao Galera concluida."
echo "================================================================"
