# OBS — Open Build Service no SLES 16 (Multi-Node)

Documentação técnica de instalação, configuração e operação do **Open Build Service (OBS)**
em topologia multi-servidor no **SUSE Linux Enterprise Server 16**.

> **Repositório base:** A instalação single-node que originou e validou esta documentação
> está em [`obs-sles16`](https://github.com/mariosergiosl/obs-sles16).
> Tudo aqui foi primeiro testado lá.

---

## Topologia

```
Internet / Clientes
        │
        ▼
┌───────────────────────────────────────────────────────────┐
│  VIP: 192.168.56.209  (keepalived — produção)             │
│  obs-nginx-01: 192.168.56.210  ◄── ativo                  │
│  obs-nginx-02: 192.168.56.211  ◄── passivo (failover)     │
└───────────────┬───────────────────────────────────────────┘
                │ upstream round-robin
        ┌───────┴────────┐
        ▼                ▼
192.168.56.212    192.168.56.213
obs-frontend-01   obs-frontend-02
Apache+Passenger  Apache+Passenger
Rails API         Rails API
        │                │
        └───────┬────────┘
                │
    ┌───────────┼───────────┬────────────────┐
    ▼           ▼           ▼                ▼
192.168.56.215  192.168.56.216  192.168.56.214  192.168.56.217/218
obs-backend-01  obs-redis-01  obs-memcache-01  obs-db-01 ◄─► obs-db-02
OBS Backend     Redis           Memcached       MariaDB Galera
srcserver       :6379           :11211          :3306
repserver
dispatcher
publisher
scheduler
+ garbd (árbitro Galera)

                Workers (pool de compilação)
                192.168.56.219  obs-worker-01  x86_64
                192.168.56.220  obs-worker-02  x86_64
                192.168.56.221  obs-worker-03  aarch64

                Infraestrutura compartilhada
                192.168.56.200  VM_Servicos
                                DNS/DHCP · LDAP (389DS) · NFS · Firewall
```

---

## Tabela de Nós

| Hostname | IP | Função | Fase |
|----------|----|--------|------|
| `obs-nginx-01` | 192.168.56.210 | NGINX Load Balancer (ativo) | 5 |
| `obs-nginx-02` | 192.168.56.211 | NGINX Load Balancer (passivo) | 5 |
| VIP NGINX | 192.168.56.209 | IP virtual keepalived | 5 |
| `obs-frontend-01` | 192.168.56.212 | Apache + Passenger + Rails API | 4 |
| `obs-frontend-02` | 192.168.56.213 | Apache + Passenger + Rails API | 4 |
| `obs-memcache-01` | 192.168.56.214 | Memcached dedicado | 2 |
| `obs-backend-01` | 192.168.56.215 | OBS Backend + árbitro Galera | 3 |
| `obs-redis-01` | 192.168.56.216 | Redis standalone | 2 |
| `obs-db-01` | 192.168.56.217 | MariaDB Galera — nó primário | 1 |
| `obs-db-02` | 192.168.56.218 | MariaDB Galera — nó secundário | 1 |
| `obs-worker-01` | 192.168.56.219 | obsworker x86_64 | 6 |
| `obs-worker-02` | 192.168.56.220 | obsworker x86_64 | 6 |
| `obs-worker-03` | 192.168.56.221 | obsworker aarch64 | 6 |
| `VM_Servicos` | 192.168.56.200 | DNS/DHCP/LDAP/NFS (existente) | — |

---

## Ordem de Instalação

A sequência respeita dependências — cada fase depende da anterior estar funcional.

| Fase | Máquina(s) | Documento |
|------|-----------|-----------|
| **1 — Banco de Dados** | obs-db-01 → obs-db-02 | [fase1-db/](docs/fase1-db/) |
| **2 — Suporte** | obs-redis-01 → obs-memcache-01 | [fase2-support/](docs/fase2-support/) |
| **3 — Backend OBS** | obs-backend-01 | [fase3-backend/](docs/fase3-backend/) |
| **4 — Frontend** | obs-frontend-01 → obs-frontend-02 | [fase4-frontend/](docs/fase4-frontend/) |
| **5 — Load Balancer** | obs-nginx-01 → obs-nginx-02 | [fase5-lb/](docs/fase5-lb/) |
| **6 — Workers** | obs-worker-01/02/03 | [fase6-workers/](docs/fase6-workers/) |

---

## Índice Completo

| Documento | Conteúdo |
|-----------|----------|
| [00-architecture.md](docs/00-architecture.md) | Decisões de arquitetura, justificativas, portas |
| [fase1-db/01-obs-db-01.md](docs/fase1-db/01-obs-db-01.md) | MariaDB primário + Galera bootstrap |
| [fase1-db/02-obs-db-02.md](docs/fase1-db/02-obs-db-02.md) | MariaDB secundário + join ao cluster |
| [fase2-support/03-obs-redis-01.md](docs/fase2-support/03-obs-redis-01.md) | Redis standalone |
| [fase2-support/04-obs-memcache-01.md](docs/fase2-support/04-obs-memcache-01.md) | Memcached dedicado |
| [fase3-backend/05-obs-backend-01.md](docs/fase3-backend/05-obs-backend-01.md) | OBS backend completo + garbd |
| [fase4-frontend/06-obs-frontend-01.md](docs/fase4-frontend/06-obs-frontend-01.md) | Primeiro frontend |
| [fase4-frontend/07-obs-frontend-02.md](docs/fase4-frontend/07-obs-frontend-02.md) | Segundo frontend + pool de sessão |
| [fase5-lb/08-obs-nginx-01.md](docs/fase5-lb/08-obs-nginx-01.md) | NGINX ativo + configuração lab e produção |
| [fase5-lb/09-obs-nginx-02.md](docs/fase5-lb/09-obs-nginx-02.md) | NGINX passivo + keepalived |
| [fase6-workers/10-obs-worker-x86.md](docs/fase6-workers/10-obs-worker-x86.md) | Workers x86_64 (01 e 02) |
| [fase6-workers/11-obs-worker-aarch64.md](docs/fase6-workers/11-obs-worker-aarch64.md) | Worker aarch64 (03) |
| [tuning.md](docs/tuning.md) | Tuning completo: MariaDB, Redis, Memcached, Apache, NGINX |
| [selinux.md](docs/selinux.md) | Políticas SELinux por nó |
| [firewall.md](docs/firewall.md) | Regras de firewall por nó |
| [troubleshooting.md](docs/troubleshooting.md) | Incidentes específicos de topologia distribuída |

---

## Configurações Versionadas

```
configs/
├── nginx/
│   ├── obs-lb.conf          # NGINX upstream + virtual host
│   └── keepalived.conf      # HA ativo/passivo com VIP
├── mariadb/
│   ├── galera-db01.cnf      # Galera nó primário
│   └── galera-db02.cnf      # Galera nó secundário
├── redis/
│   └── default.conf         # Redis standalone com persistência
├── memcached/
│   └── memcached.conf       # Memcached com limite de memória
├── apache/
│   ├── passenger.conf       # Phusion Passenger
│   └── obs-vhost.conf       # VirtualHost OBS
└── selinux/
    ├── obsredis.te           # Política SELinux backend
    └── obs-apache.te         # Política SELinux frontend
```

---

## Diferenças em Relação ao Single-Node

As principais diferenças de configuração entre [`obs-sles16`](https://github.com/mariosergiosl/obs-sles16)
e este repositório estão em [docs/00-architecture.md](docs/00-architecture.md).

Em cada seção deste repositório há um bloco **"No single-node"** indicando
o que muda em relação à instalação de laboratório.

---

## Referências

- [OBS Admin Guide](https://openbuildservice.org/help/manuals/obs-admin-guide/)
- [MariaDB Galera Cluster](https://mariadb.com/kb/en/galera-cluster/)
- [NGINX Load Balancing](https://nginx.org/en/docs/http/load_balancing.html)
- [keepalived Documentation](https://keepalived.readthedocs.io/)
- Repositório base: [`obs-sles16`](https://github.com/mariosergiosl/obs-sles16)
