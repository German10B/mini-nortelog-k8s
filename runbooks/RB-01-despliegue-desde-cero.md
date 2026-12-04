# RB-01 — Despliegue desde cero

| Campo | Valor |
|---|---|
| Runbook | RB-01 |
| Versión | 1.0 |
| Fecha | 2026-12-04 |
| Autor | Germán Díez Beltrán (German10B) |
| Alcance | Clúster k3d `mini-nortelog` y namespace `mini-nortelog` |
| Tiempo estimado | 3-5 min con imágenes descargadas; 3 m 09 s medidos en Raspberry Pi 4 |

## Objetivo

Levantar el entorno completo de Mini-Nortelog en un equipo que no tiene clúster:
crear el clúster k3d, crear el Secret de PostgreSQL desde el `.env`, desplegar
los manifiestos y comprobar que las tres URLs responden.

## Precondiciones

- Docker en marcha (`docker info` responde sin errores).
- `k3d` 5.9.0, `kubectl` 1.37.2, `make` y `curl` en el `PATH`.
- Puerto **8080** libre en el equipo.
- Unos **4 GB de RAM** disponibles.
- No debe existir ya un clúster con el mismo nombre: k3d rechaza crear uno
  duplicado. Si existe, bórralo antes con `make destroy`.

## Procedimiento

### 1. Comprobar las herramientas

```bash
docker --version
k3d version
kubectl version --client
```

Si alguna falta, no sigas: el fallo aparecerá más tarde y con peor mensaje.

### 2. Clonar el repositorio

```bash
git clone https://github.com/German10B/mini-nortelog-k8s.git
cd mini-nortelog-k8s
```

### 3. Crear el fichero de credenciales

```bash
cp .env.example .env
```

Edita `.env` y pon una contraseña real en `POSTGRES_PASSWORD`. Ese fichero está
en el `.gitignore`: no se sube nunca. El Secret del clúster se genera a partir de
él, no de un YAML versionado.

### 4. Crear el clúster

```bash
make cluster
```

Crea 1 server y 2 agents con la imagen fijada en `k3d/cluster.yaml` y publica
el puerto 8080 del equipo en el 80 del balanceador. Comprobación:

```bash
k3d cluster list
kubectl get nodes
```

Deben aparecer tres nodos (`server-0`, `agent-0`, `agent-1`) en `Ready`.

### 5. Crear el Secret

```bash
make secret
```

Aplica primero el namespace y luego crea el Secret `postgres-credentials` desde
el `.env` con `kubectl create secret`; es re-ejecutable.

### 6. Desplegar

```bash
make deploy
```

Aplica `k8s/` con Kustomize y espera a que los cuatro Deployments terminen su
rollout. No continúes hasta que el comando salga sin error.

### 7. Probar las URLs

```bash
make test
```

Debe imprimir tres líneas `OK` (`web`, `envios`, `adminer`). Desde el navegador:

- <http://web.nortelog.localhost:8080>
- <http://envios.nortelog.localhost:8080>
- <http://adminer.nortelog.localhost:8080>

## Verificación final

- [ ] `kubectl -n mini-nortelog get pods` muestra todos los Pods `Running` y
      `READY` (2 web, 3 envíos, 1 postgres, 1 adminer).
- [ ] `kubectl -n mini-nortelog get ingress` muestra el Ingress `nortelog` con
      sus tres hosts.
- [ ] La web muestra el nombre de la empresa, el autor y la fecha.
- [ ] Envíos devuelve un `Hostname` distinto al recargar (hay 3 Pods).
- [ ] Adminer conecta con servidor `postgres`, usuario y base del `.env`.
- [ ] `kubectl -n mini-nortelog get pvc` muestra `postgres-data` como `Bound`.

## Problemas conocidos

| Síntoma | Causa | Solución |
|---|---|---|
| `k3d: command not found` | Shell no interactiva sin `~/bin` en el `PATH` | Usar un shell de login (`bash -lc`) o añadir `PATH=$HOME/bin:$PATH` |
| `make test` falla justo después de `make deploy` | Traefik aún está asentando el Ingress | El target reintenta 5 veces; si persiste, `kubectl -n mini-nortelog get ingress -o wide` |
| Adminer muestra `RESTARTS 1` | Arrancó antes que PostgreSQL | Se recupera solo; `kubectl -n mini-nortelog rollout status deploy/adminer` |
| Los Pods tardan en pasar a `Ready` tras `make start` | Los contenedores-nodo se reinician y las sondas vuelven a pasar | Esperar ~1 min; `kubectl get pods -w` |
| `bind: address already in use` al crear el clúster | Puerto 8080 ocupado | Liberar el puerto o cambiarlo en `k3d/cluster.yaml` |
| El equipo se queda sin memoria | 4 GB justos | `make stop`; volver con `make start` sin perder datos |
| Descarga de imágenes muy lenta | Red o Docker Hub | `make images` importa las imágenes al clúster una sola vez |

## Parar, arrancar y destruir

```bash
make stop      # libera RAM, conserva los datos
make start     # vuelve a levantar el mismo clúster
make destroy   # borra el clúster y el volumen de PostgreSQL
```

Aviso: `make destroy` **borra los datos** (prueba 6c de `docs/pruebas.md`). Si
necesitas conservarlos, exporta antes (usuario y base son los del `.env`; en el
ejemplo son `nortelog` y `nortelog`):

```bash
kubectl -n mini-nortelog exec deploy/postgres -- \
  pg_dump -U <usuario> <base> > copia.sql
```

## Referencias

- `docs/pruebas.md` — pruebas y tiempos de referencia.
- `docs/adr/001-k3d.md` — por qué k3d.
- `README.md` — visión general y arquitectura.
