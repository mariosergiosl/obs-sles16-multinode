# 00 — Arquitetura e Decisões Técnicas

Visão geral da topologia, justificativas de cada decisão de arquitetura,
mapa de portas e diferenças em relação ao single-node.

---

## Decisões de Arquitetura

### Banco de Dados — MariaDB Galera (2 nós + árbitro)

**Escolha:** MariaDB Galera Cluster com 2 nós de dados (`obs-db-01`, `obs-db-02`)
e 1 árbitro `garbd` rodando em `obs-backend-01`.

**Por quê Galera:**
Galera 4 (integrado ao MariaDB 10.4+) é estável em produção desde 2019.
Oferece replicação síncrona multi-master — qualquer nó aceita escrita
e replica para os demais antes de confirmar o commit. Não há lag de replicação.

**Por quê 2 nós + árbitro e não 3 nós completos:**
Galera exige quórum (maioria dos nós ativos) para operar. Com 2 nós,
um nó caindo causa split-brain — nenhum dos dois sabe se o outro está down
ou se é ele que perdeu a rede. O árbitro `garbd` resolve isso: é um processo
leve (sem dados) que participa do quórum sem armazenar nada.
Resultado: 2 nós completos + 1 árbitro = quórum de 3 com custo de 2 VMs de dados.

**Atenção operacional:**
- Bootstrap manual necessário na primeira inicialização (documentado em [01-obs-db-01.md](fase1-db/01-obs-db-01.md))
- Se os 2 nós caírem simultaneamente, bootstrap manual é necessário novamente
- Nunca iniciar ambos os nós com `--wsrep-new-cluster` ao mesmo tempo

---

### Redis — Standalone (com seção de evolução para Sentinel)

**Escolha:** Redis standalone em nó dedicado (`obs-redis-01`).

**Por quê não Sentinel por padrão:**
O Redis no OBS gerencia fila de jobs assíncronos e eventos do backend.
Se o Redis cair, builds param mas não há perda de dados — os jobs são
retomados. A complexidade operacional do Sentinel (3 nós mínimos para
quórum, configuração de failover automático) não justifica o ganho
para este componente específico do OBS.

**Evolução para Sentinel:**
Se o ambiente exigir HA total, ver seção "Evolução para Redis Sentinel"
em [03-obs-redis-01.md](fase2-support/03-obs-redis-01.md).

---

### Load Balancer — NGINX com keepalived

**Escolha:** NGINX para load balancing HTTP/HTTPS com keepalived para VIP.

**Por quê NGINX e não HAProxy:**
NGINX é mais leve, já familiar como servidor web (os frontends usam Apache,
mas o LB não precisa de complexidade extra), tem configuração mais simples
para upstream round-robin com health check passivo, e é o padrão para
este tipo de topologia OBS.

**Modo lab (documentado):** 1 nó NGINX único sem keepalived.
**Modo produção (documentado):** 2 nós NGINX + keepalived + VIP 192.168.56.209.

---

### Frontend — Apache + Passenger (2 nós)

**Por quê não NGINX também para o frontend:**
O OBS Rails API usa Phusion Passenger, que tem módulo nativo para Apache
(`mod_passenger`). A integração com NGINX existe mas é mais complexa e
menos testada com a versão atual do OBS. Apache no frontend, NGINX no LB.

**Sessões compartilhadas:**
Os dois frontends compartilham o mesmo Memcached (`obs-memcache-01:11211`)
para armazenamento de sessões Rails. Sem isso, um usuário autenticado
no frontend-01 seria deslogado ao ser roteado para o frontend-02.

---

### Workers — Por arquitetura de CPU

**Como o obsworker funciona:**
O worker cria **chroots isolados** para cada build. O sistema operacional
do worker em si não precisa ser a mesma versão do pacote sendo compilado —
o OBS baixa automaticamente o chroot correto (SLES 12 SP2, SLES 15, SLES 16,
openSUSE Leap etc.) a partir dos repositórios configurados.

**O que de fato diferencia workers é a arquitetura de CPU:**
Um worker x86_64 não pode compilar para aarch64 — o hardware precisa
ser compatível ou emulação deve estar configurada (QEMU, não documentado aqui).

**Distribuição de workers:**

| Worker | Arquitetura | Compila para |
|--------|------------|--------------|
| obs-worker-01 | x86_64 | SLES 12 SP2 → SLES 16, openSUSE Leap |
| obs-worker-02 | x86_64 | Redundância / paralelismo |
| obs-worker-03 | aarch64 | SLES 15/16 ARM |

---

### Por que tudo SLES 16

Manter toda a infraestrutura na mesma versão de SO simplifica:
- Gestão de patches (único ciclo de atualização)
- Políticas SELinux consistentes entre nós
- Repositórios OBS idênticos em todos os nós
- Suporte SUSE unificado

O único ponto onde isso poderia ser questionado são os workers aarch64 —
se não houver hardware ARM disponível com SLES 16, openSUSE Leap 15.x
em aarch64 é uma alternativa aceitável, mas foge do escopo deste repositório.

---

## Mapa de Portas por Nó

### obs-nginx-01 / obs-nginx-02

| Porta | Protocolo | Direção | Origem/Destino | Função |
|-------|-----------|---------|----------------|--------|
| 80 | TCP | entrada | qualquer | HTTP (redireciona para 443) |
| 443 | TCP | entrada | qualquer | HTTPS — proxy para frontends |
| 112 | TCP/UDP | entrada | obs-nginx-02 | VRRP keepalived (produção) |

### obs-frontend-01 / obs-frontend-02

| Porta | Protocolo | Direção | Origem/Destino | Função |
|-------|-----------|---------|----------------|--------|
| 443 | TCP | entrada | obs-nginx-01/02 | HTTPS — Rails API |
| 82 | TCP | entrada | obs-nginx-01/02 | OBS interno Apache |
| 11211 | TCP | saída | obs-memcache-01 | Sessões Rails |
| 6379 | TCP | saída | obs-redis-01 | Fila de jobs |
| 3306 | TCP | saída | obs-db-01/02 | MariaDB |
| 5252 | TCP | saída | obs-backend-01 | Source Server |
| 5352 | TCP | saída | obs-backend-01 | Repo Server |

### obs-backend-01

| Porta | Protocolo | Direção | Origem/Destino | Função |
|-------|-----------|---------|----------------|--------|
| 5252 | TCP | entrada | frontends, workers | Source Server |
| 5352 | TCP | entrada | frontends, workers | Repo Server |
| 4567 | TCP | entrada | obs-db-01/02 | Galera árbitro (garbd) |
| 3306 | TCP | saída | obs-db-01/02 | MariaDB |
| 6379 | TCP | saída | obs-redis-01 | Redis |

### obs-redis-01

| Porta | Protocolo | Direção | Origem/Destino | Função |
|-------|-----------|---------|----------------|--------|
| 6379 | TCP | entrada | frontends, backend | Redis |

### obs-memcache-01

| Porta | Protocolo | Direção | Origem/Destino | Função |
|-------|-----------|---------|----------------|--------|
| 11211 | TCP | entrada | frontends | Sessões Rails |

### obs-db-01 / obs-db-02

| Porta | Protocolo | Direção | Origem/Destino | Função |
|-------|-----------|---------|----------------|--------|
| 3306 | TCP | entrada | frontends, backend | MariaDB cliente |
| 4567 | TCP | bidirecional | obs-db-01 ↔ obs-db-02, garbd | Galera replicação |
| 4568 | TCP | bidirecional | obs-db-01 ↔ obs-db-02 | Galera IST |
| 4444 | TCP | bidirecional | obs-db-01 ↔ obs-db-02 | Galera SST (rsync/mariabackup) |

### obs-worker-01/02/03

| Porta | Protocolo | Direção | Origem/Destino | Função |
|-------|-----------|---------|----------------|--------|
| 5252 | TCP | saída | obs-backend-01 | Source Server |
| 5352 | TCP | saída | obs-backend-01 | Repo Server |

---

## Diferenças vs Single-Node (obs-sles16)

| Aspecto | Single-Node | Multi-Node |
|---------|-------------|------------|
| MariaDB | localhost | obs-db-01:3306 / obs-db-02:3306 (Galera) |
| Redis | 127.0.0.1:6379 | obs-redis-01:6379 |
| Memcached | 127.0.0.1:11211 | obs-memcache-01:11211 |
| BSConfig.pm `$redisserver` | `redis://127.0.0.1:6379` | `redis://192.168.56.216:6379` |
| BSConfig.pm `$srcserver` | não configurado | `http://192.168.56.215:5252` |
| BSConfig.pm `$reposerver` | não configurado | `http://192.168.56.215:5352` |
| database.yml host | localhost | 192.168.56.217 (com failover para .218) |
| Memcached em config Rails | localhost | 192.168.56.214:11211 |
| Load Balancer | não existe | obs-nginx-01 (+ obs-nginx-02 em produção) |
| SELinux — obsredis | aplicado no mesmo nó | aplicado em obs-backend-01 |
| SELinux — obs-apache | aplicado no mesmo nó | aplicado em obs-frontend-01/02 |
| Firewall | portas internas livres | regras por origem entre nós |
