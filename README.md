# mini-nortelog-k8s

[![ci](https://github.com/German10B/mini-nortelog-k8s/actions/workflows/ci.yml/badge.svg)](https://github.com/German10B/mini-nortelog-k8s/actions/workflows/ci.yml)

## 1. Qué es

NorteLog es una empresa de logística ficticia. Este repositorio despliega cuatro
de sus servicios en un clúster de Kubernetes local creado con k3d: la web
corporativa con nginx, el seguimiento de envíos con `traefik/whoami`, PostgreSQL
con datos persistentes y Adminer para administrarla. Los tres se publican a
través del Ingress de Traefik que ya trae K3s.

Todo es declarativo, las imágenes llevan versión fija y el ciclo de vida
completo (crear, desplegar, probar, parar, borrar) cabe en un `Makefile`: quien
tenga Docker, k3d y kubectl tiene el mismo entorno funcionando en unos minutos,
sin escribir un solo comando de `kubectl` a mano.

> Mini-Nortelog runs the services of a fictional logistics company on a local
> Kubernetes cluster (k3d): website, shipment tracking, persistent PostgreSQL
> and Adminer behind Traefik, deployed from scratch with one `make` command.

## 2. Arquitectura

El proyecto se entiende en dos niveles: dónde vive el clúster y qué hay dentro
de él. La decisión de usar k3d y sus limitaciones están razonadas en
[`docs/adr/001-k3d.md`](docs/adr/001-k3d.md).

### Nivel exterior: tu equipo y los contenedores de k3d

```mermaid
flowchart TB
    subgraph EQUIPO["Tu equipo"]
        NAV["Navegador<br/>web.nortelog.localhost:8080"]
        subgraph SO["WSL2 con Ubuntu, o Debian en Raspberry Pi"]
            DOCK["Docker"]
            subgraph K3D["Contenedores de k3d: cluster mini-nortelog"]
                LB["serverlb<br/>8080:80"]
                S0["server-0<br/>K3s + Traefik + local-path"]
                A0["agent-0"]
                A1["agent-1"]
            end
        end
    end
    NAV -->|"HTTP :8080"| LB
    LB --> S0
    S0 --- A0
    S0 --- A1
```

k3d no instala Kubernetes en el equipo: crea **contenedores Docker** que hacen
de nodos. El `server` es el control-plane de K3s y lleva lo que el proyecto
necesita de serie: el Ingress de Traefik, el provisionador `local-path` que
atiende los PVC y CoreDNS. Los dos `agents` son los nodos donde se reparten los
Pods. El `serverlb` es el balanceador de k3d y publica el puerto 80 del clúster
en el 8080 del equipo, que es el que abre el navegador. Basta con que el
navegador resuelva `*.localhost` al propio equipo (lo hace solo) y pida el
nombre del servicio en la cabecera `Host`.

### Nivel interior: el namespace `mini-nortelog`

```mermaid
flowchart LR
    ING["Ingress nortelog<br/>Traefik"] --> SW["Service web :80"]
    ING --> SE["Service envios :80"]
    ING --> SA["Service adminer :8080"]

    SW --> DW["Deployment web<br/>2 replicas"]
    SE --> DE["Deployment envios<br/>3 replicas + sondas"]
    SA --> DA["Deployment adminer<br/>1 replica"]

    CM["ConfigMap web-index<br/>index.html"] -.-> DW
    DA -->|"ADMINER_DEFAULT_SERVER=postgres"| SP["Service postgres :5432"]
    SP --> DP["Deployment postgres<br/>1 replica"]
    SEC["Secret postgres-credentials<br/>creado con make secret"] -.-> DP
    DP --- PV["PVC postgres-data 1 Gi<br/>StorageClass local-path"]
```

Los tres nombres de host entran por el mismo Ingress y cada uno enruta a su
Service; los Services solo hablan con Pods que pasan la readinessProbe. Objetos
que se crean (`kubectl apply -k k8s/`):

| Objeto | Nombres | Detalle |
|---|---|---|
| Namespace | `mini-nortelog` | Todo el proyecto vive aquí |
| Deployments | `web` (2), `envios` (3), `postgres` (1), `adminer` (1) | Con `requests`/`limits` en todos los contenedores |
| Services | `web` :80, `envios` :80, `postgres` :5432, `adminer` :8080 | ClusterIP; Adminer usa el nombre `postgres` |
| Ingress | `nortelog` | `ingressClassName: traefik`, 3 reglas `Host` |
| ConfigMap | `web-index` | El `index.html` de la web, montado en nginx |
| Secret | `postgres-credentials` | **No está en Git**: lo crea `make secret` desde el `.env` |
| PVC | `postgres-data` | 1 Gi, `storageClassName: local-path` |

## 3. Tecnologías

| Herramienta | Versión | Para qué se usa |
|---|---|---|
| k3d | 5.9.0 | Crea el clúster Kubernetes con contenedores Docker |
| K3s | `rancher/k3s:v1.37.2-k3s1` | La distribución de Kubernetes que corre dentro de esos contenedores |
| kubectl | 1.37.2 | Aplicar manifiestos y comprobar el estado |
| Docker | 29.10.1 | Motor bajo k3d (y donde se importan las imágenes) |
| Traefik | La del Ingress de K3s | Enrutar los 3 hostnames al Service correcto |
| local-path | La de K3s | Provisionar el volumen del PVC en el nodo |
| nginx | `nginx:1.31.10-alpine` | Servir la web corporativa |
| whoami | `traefik/whoami:v1.12.0` | Simular el seguimiento de envíos y mostrar qué Pod responde |
| PostgreSQL | `postgres:18.7-alpine` | Base de datos de envíos, con PVC |
| Adminer | `adminer:6.3.1` | Administración web de la base de datos |
| GNU Make | 4.4.1 | Orquestar todo el ciclo de vida |
| GitHub Actions | — | Pipeline: validar y desplegar de verdad en un runner limpio |
| yamllint 1.37.1 · kubeconform 0.8.0 · gitleaks 8.30.1 | — | Validación de YAML, esquemas de Kubernetes y secretos |

## 4. Requisitos previos

| Requisito | Versión probada |
|---|---|
| Docker | 29.10.1 |
| k3d | 5.9.0 |
| kubectl | 1.37.2 |
| make y curl | GNU Make 4.4.1, curl 8.14.1 |

Probado en **Raspberry Pi 4 (4 GB de RAM, ARM64) con Raspberry Pi OS sobre
Debian 13 trixie** y, en cada push, en **GitHub Actions** (ubuntu-latest,
x86_64). El equivalente en Windows es **WSL2 con Ubuntu** con Docker
funcionando: el `k3d/cluster.yaml` es el mismo. Todas las imágenes, incluida la
de K3s, son multi-arquitectura (arm64 y amd64), así que el clúster sale igual en
un portátil que en la Pi.

Hace falta alrededor de **4 GB de RAM** libre: un server, dos agents y los
cuatro servicios. Si el equipo va justo, `make stop` libera la memoria sin
perder los datos y `make start` lo vuelve a levantar.

## 5. Cómo levantarlo

```bash
git clone https://github.com/German10B/mini-nortelog-k8s.git
cd mini-nortelog-k8s
cp .env.example .env          # pon una clave de verdad en POSTGRES_PASSWORD
make cluster secret deploy test
```

Las URLs, desde el navegador del equipo:

- Web: <http://web.nortelog.localhost:8080>
- Envíos: <http://envios.nortelog.localhost:8080>
- Adminer: <http://adminer.nortelog.localhost:8080> (sistema: PostgreSQL,
  servidor: `postgres`, usuario y base los del `.env`)

`make help` recuerda el resto:

| Comando | Qué hace |
|---|---|
| `make cluster` | Crea el clúster desde `k3d/cluster.yaml` |
| `make secret` | Crea el Secret de PostgreSQL a partir del `.env` |
| `make deploy` | Aplica los manifiestos con `kubectl apply -k` y espera los rollouts |
| `make test` | Comprueba con `curl` que las 3 URLs responden |
| `make images` | Importa las imágenes al clúster con `k3d image import` (trabajo sin Docker Hub) |
| `make stop` / `make start` | Paran y arrancan el clúster sin borrarlo |
| `make destroy` | Borra el clúster (y con él el volumen de PostgreSQL) |

La primera vez tarda unos minutos porque hay que descargar el clúster y las
imágenes; en la Pi, de cero a las 3 URLs en verde: **3 m 09 s**. El paso a paso,
con verificación y problemas conocidos, está en
[`runbooks/RB-01-despliegue-desde-cero.md`](runbooks/RB-01-despliegue-desde-cero.md).

## 6. Estructura del repositorio

```
mini-nortelog-k8s/
├── README.md
├── LICENSE                      # MIT
├── .gitignore                   # .env y kubeconfig fuera de Git
├── .env.example                 # credenciales de ejemplo
├── .yamllint                    # config de yamllint para la pipeline
├── Makefile                     # ciclo de vida completo
├── k3d/
│   └── cluster.yaml             # clúster como código (1 server + 2 agents)
├── k8s/
│   ├── kustomization.yaml       # namespace + etiqueta part-of + recursos
│   ├── namespace.yaml
│   ├── ingress.yaml             # 3 hosts con Traefik
│   ├── web/                     # configmap (index.html), deployment, service
│   ├── envios/                  # deployment con sondas, service
│   ├── postgres/                # deployment, service, pvc (el Secret NO)
│   └── adminer/                 # deployment, service
├── docs/
│   ├── pruebas.md               # las 7 pruebas con evidencias reales
│   └── adr/
│       └── 001-k3d.md           # por qué k3d y qué limitaciones tiene
├── runbooks/
│   └── RB-01-despliegue-desde-cero.md
└── .github/workflows/
    └── ci.yml                   # validar + desplegar en k3d
```

Cada servicio tiene su carpeta con un objeto por fichero, y un único
`kustomization.yaml` en `k8s/` agrupa todo con el namespace común y la etiqueta
`part-of: mini-nortelog` que llevan todos los objetos.

## 7. Pruebas realizadas

Las siete pruebas del proyecto se ejecutaron sobre el clúster real de la
Raspberry Pi 4, con comandos y salidas reales, y están documentadas con detalle
en [`docs/pruebas.md`](docs/pruebas.md):

| # | Prueba | Resultado |
|---|---|---|
| 1 | Autorreparación | Se borra un Pod de la web y el Deployment crea otro en ~9 s |
| 2 | Reparto de carga | 9 peticiones a Envíos atendidas por los 3 Pods, en round-robin |
| 3 | Escalado | Envíos pasa de 3 a 5 réplicas en ~3 s y vuelve a 2 sin cortes |
| 4 | Actualización y vuelta atrás | `rollout status` de whoami v1.12.0 a v1.11.0 (~11 s) y `rollout undo` (~14 s) |
| 5 | Caída de un nodo | `agent-1` parado 3 m 39 s: los 3 servicios siguen respondiendo y los Pods vuelven en ~10 s |
| 6 | Persistencia en tres niveles | La tabla sobrevive a borrar el Pod y a `make stop`/`make start`, pero **se pierde con `make destroy`** |
| 7 | Reconstrucción total | De clúster borrado a las 3 URLs en verde: **3 m 09 s** |

La prueba 6 es la más interesante: `local-path` guarda el volumen dentro del
sistema de ficheros del contenedor que hace de nodo, así que el dato aguanta
fallos de Pod y paradas del clúster, pero muere cuando k3d borra los
contenedores. Un PVC no es un backup.

## 8. Limitaciones

Este proyecto es formativo y demuestra el ciclo de vida, no un entorno de
producción. Lo que no es de producción, y por qué:

- **k3d**: los nodos son contenedores Docker en un solo equipo. No hay alta
  disponibilidad real del control-plane (un único server) ni tolerancia a la
  pérdida del equipo. Sirve para aprender y para reproducir entornos, no para
  servir tráfico.
- **local-path**: el almacenamiento vive dentro del nodo contenedor. No hay
  replicación del volumen y `make destroy` se lleva los datos por delante
  (prueba 6c). Para sobrevivir a la destrucción del clúster haría falta
  almacenamiento externo o copias con `pg_dump`.
- **PostgreSQL con una réplica**: sin replicación, sin failover y sin copias
  programadas. Un `Deployment` con estrategia `Recreate` para no pelearse con un
  PVC `ReadWriteOnce`; en producción sería un `StatefulSet` con un operador.
- **Secret a mano**: se crea con `make secret` y vive en el clúster. En un
  entorno real se gestionaría con Sealed Secrets, SOPS o un gestor externo.
- **Sin TLS**: el Ingress solo sirve HTTP y los nombres `*.localhost` no salen
  del equipo.
- **Sin métricas ni logs centralizados**, sin `NetworkPolicy`, sin
  `HorizontalPodAutoscaler` y sin límites de recursos por namespace (`LimitRange`
  o `ResourceQuota`).
- **Un solo entorno**: no hay overlays de Kustomize para separar desarrollo y
  producción.

## 9. Lo que he aprendido

Montar el clúster con k3d me enseñó que un Kubernetes "de verdad" cabe en
hardware modesto y que el estado deseado hace la mitad del trabajo: borras un
Pod y vuelve solo, sin que nadie intervenga. También aprendí que la persistencia
no la da el PVC, la da dónde esté el volumen: hasta que no destruí el clúster y
vi la base de datos vacía no entendí del todo qué hace `local-path`. Fijar cada
versión (incluidas las etiquetas internas de k3d, que van sin la "v") me ahorró
sorpresas, y la pipeline me obligó a depurar un fallo real de GitHub Actions:
una URL partida con continuaciones acababa con espacios dentro y el `curl` no
resolvía el host. Lo que más valoro es haber entendido que una pipeline que
despliega de verdad en un runner limpio demuestra mucho más que una que solo
pasa el linter.

Qué mejoraría: separar entornos con overlays de Kustomize, añadir TLS y
`NetworkPolicy`, poner copias automáticas de PostgreSQL (un `CronJob` con
`pg_dump` a un volumen externo) y métricas con `kube-prometheus-stack`.

## 10. Autor y licencia

Germán Díez Beltrán ([@German10B](https://github.com/German10B)), estudiante de
ASIR. Proyecto bajo licencia [MIT](LICENSE).

NorteLog es una empresa **ficticia** creada para este ejercicio: los datos, los
envíos y la web no corresponden a ninguna empresa real. El repositorio es un
trabajo formativo del ciclo de Administración de Sistemas Informáticos en Red.
