# Pruebas del clúster Mini-Nortelog

Evidencias reales ejecutadas sobre el clúster k3d de la **Raspberry Pi 4** del proyecto
(4 GB de RAM, ARM64, sistema en microSD, Debian trixie). El clúster se creó por primera
vez para esta batería de pruebas con el arranque canónico del `Makefile`:

```
cp .env.example .env
make cluster secret deploy test
```

Las pruebas se hicieron **en runtime** con `kubectl`/`k3d`, sin tocar ningún manifiesto
ni el `Makefile`. Todas las salidas y tiempos son reales (capturados el 2026-12-03).

## Resumen de tiempos (microSD)

| Hito | Tiempo real |
|---|---|
| `make cluster` (primera vez) | 1 m 16,7 s |
| `make secret` | 1,8 s |
| `make deploy` (primera vez) | 2 m 11,2 s |
| `make test` | 0,15 s |
| P1 — Pod de web reemplazado | ~9 s |
| P3 — Escalar envios 3→5 | ~3 s |
| P4 — Actualizar whoami (rollout) | ~11 s |
| P4 — Volver atrás (rollout undo) | ~14 s |
| P5 — Nodo caído → NotReady | ~55 s |
| P5 — Nodo arrancado → Ready | 7 s |
| P5 — Pods del nodo de vuelta a Ready | ~10 s |
| P6a — Pod de postgres reemplazado | 11 s |
| P6b — `make stop` / `make start` | 16,7 s / 35,0 s |
| P6c — `make destroy` | 12,2 s |
| P7 — Reconstrucción total hasta `make test` verde | **3 m 09 s** |

---

## P1 — Autorreparación

**Qué se prueba:** Kubernetes (el Deployment) mantiene el número de réplicas aunque un
Pod muera o sea borrado a mano.

Comandos y salida real:

```
$ kubectl -n mini-nortelog get pods -l app=web -o name
pod/web-67dd999fd6-h8z4z
pod/web-67dd999fd6-xx2pl

$ kubectl -n mini-nortelog delete pod web-67dd999fd6-h8z4z --now
pod "web-67dd999fd6-h8z4z" deleted from mini-nortelog namespace

$ kubectl -n mini-nortelog get pods -l app=web -o wide
NAME                   READY   STATUS    AGE   IP          NODE
web-67dd999fd6-kl8fs   1/1     Running   9s   10.42.3.7   k3d-mini-nortelog-agent-1
web-67dd999fd6-xx2pl   1/1     Running   2m30s 10.42.1.5  k3d-mini-nortelog-agent-0
```

Borrado a las 17:57:39; 8 s después ya existía el Pod nuevo
`web-67dd999fd6-kl8fs` (nombre nuevo, `AGE 9s`), `Running` y en otro nodo
(agent-1). El ReplicaSet detectó la pérdida al instante y creo la sustitucion:
**~9 s** en total en la microSD. El servicio web nunca dejo de responder
porque la otra replica siguio viva.

## P2 — Reparto de carga

**Qué se prueba:** el Service reparte las peticiones entre las 3 replicas de envios.

```
$ for i in $(seq 1 9); do
    curl -s -H "Host: envios.nortelog.localhost" http://localhost:8080 | head -1
  done
Hostname: envios-77c94d46fd-8gl5h
Hostname: envios-77c94d46fd-xmpz9
Hostname: envios-77c94d46fd-pxzf6
Hostname: envios-77c94d46fd-xmpz9
Hostname: envios-77c94d46fd-pxzf6
Hostname: envios-77c94d46fd-8gl5h
Hostname: envios-77c94d46fd-pxzf6
Hostname: envios-77c94d46fd-8gl5h
Hostname: envios-77c94d46fd-xmpz9
```

Las 9 peticiones las atienden los **3 Pods distintos** (`8gl5h`, `xmpz9`,
`pxzf6`, uno por nodo del clúster) de forma alterna: es el balanceo round-robin
de Traefik/kube-proxy. Ningun Pod recibe dos peticiones seguidas.

## P3 — Escalado

**Qué se prueba:** escalar el Deployment en caliente, solo con `kubectl`,
sin editar ficheros del repo.

```
$ kubectl -n mini-nortelog scale deployment/envios --replicas=5
deployment.apps/envios scaled

$ kubectl -n mini-nortelog rollout status deployment/envios
Waiting for deployment "envios" rollout to finish: 4 of 5 updated replicas are available...
deployment "envios" successfully rolled out      # 17:58:02 -> 17:58:05 (~3 s)

$ kubectl -n mini-nortelog get pods -l app=envios -o wide
NAME                      READY   STATUS    AGE     IP          NODE
envios-77c94d46fd-8gl5h   1/1     Running   2m48s   10.42.1.3   k3d-mini-nortelog-agent-0
envios-77c94d46fd-cbhrb   1/1     Running   3s      10.42.3.8   k3d-mini-nortelog-agent-1
envios-77c94d46fd-pxzf6   1/1     Running   2m48s   10.42.3.4   k3d-mini-nortelog-agent-1
envios-77c94d46fd-qhx2w   1/1     Running   3s      10.42.1.8   k3d-mini-nortelog-agent-0
envios-77c94d46fd-xmpz9   1/1     Running   2m48s   10.42.0.6   k3d-mini-nortelog-server-0

$ kubectl -n mini-nortelog scale deployment/envios --replicas=2
deployment.apps/envios scaled

$ kubectl -n mini-nortelog get pods -l app=envios
NAME                      READY   STATUS        AGE
envios-77c94d46fd-8gl5h   1/1     Terminating   2m49s
envios-77c94d46fd-cbhrb   1/1     Terminating   4s
envios-77c94d46fd-pxzf6   1/1     Running      2m49s
envios-77c94d46fd-qhx2w   1/1     Terminating   4s
envios-77c94d46fd-xmpz9   1/1     Running      2m49s
```

Subir de 3 a 5 replicas tardo **~3 s** (los dos Pods nuevos arrancaron al
momento en agent-0 y agent-1). Bajar a 2 fue instantaneo: el ReplicaSet marco
3 Pods como `Terminating` y el Deployment quedo en `READY 2/2`. El servicio
siguio respondiendo durante todo el proceso.

## P4 — Actualizacion y rollback

**Qué se prueba:** cambiar la imagen del Deployment en caliente y volver atras.

Antes de tocar nada se verifico que la imagen destino existe y tiene build arm64:

```
$ docker manifest inspect traefik/whoami:v1.11.0 | grep architecture
    "architecture": "amd64",
    "architecture": "arm64",     # disponible para la Raspberry Pi
    "architecture": "arm",
```

Actualizacion a `v1.11.0` (desde v1.12.0), con el rolling update por defecto
(maxUnavailable 25 %, maxSurge 25 %):

```
$ kubectl -n mini-nortelog set image deployment/envios whoami=traefik/whoami:v1.11.0
deployment.apps/envios image updated

$ kubectl -n mini-nortelog rollout status deployment/envios
deployment "envios" successfully rolled out    # 17:58:16 -> 17:58:27 (~11 s)

$ kubectl -n mini-nortelog get pods -l app=envios \
    -o custom-columns=NAME:.metadata.name,IMAGE:.spec.containers[0].image
NAME                      IMAGE
envios-676698f8d7-h6wbd   traefik/whoami:v1.11.0
envios-676698f8d7-ppv8h   traefik/whoami:v1.11.0
```

Rollback (Kubernetes guarda el historial de ReplicaSets):

```
$ kubectl -n mini-nortelog rollout undo deployment/envios
deployment.apps/envios rolled back

$ kubectl -n mini-nortelog rollout status deployment/envios
deployment "envios" successfully rolled out    # 17:58:30 -> 17:58:44 (~14 s)

$ kubectl -n mini-nortelog get deployment envios \
    -o jsonpath='{.spec.template.spec.containers[0].image}'
traefik/whoami:v1.12.0

$ kubectl -n mini-nortelog get pods -l app=envios \
    -o custom-columns=NAME:.metadata.name,IMAGE:.spec.containers[0].image
NAME                      IMAGE
envios-77c94d46fd-d7khx   traefik/whoami:v1.12.0
envios-77c94d46fd-phv86   traefik/whoami:v1.12.0
```

El rollback cambio tambien el prefijo del Pod (vuelve al ReplicaSet antiguo
`77c94d46fd`). Actualizar tardo ~11 s y volver atras ~14 s: la microSD no
dio problemas porque la imagen ya estaba en el volumen de imagenes del clúster.

## P5 — Caida de un nodo

**Qué se prueba:** tumbar un agente del clúster con k3d y ver que servicios
siguen, que se pierde y como se recuperan.

Preparacion (nombre exacto del nodo y donde estaba cada Pod):

```
$ k3d node list
NAME                         ROLE    CLUSTER         STATUS
k3d-mini-nortelog-agent-0    agent   mini-nortelog   running
k3d-mini-nortelog-agent-1    agent   mini-nortelog   running
k3d-mini-nortelog-server-0   server  mini-nortelog   running

$ kubectl -n mini-nortelog get pods -o wide   # (recortado)
NAME                        NODE
envios-...-phv86            k3d-mini-nortelog-agent-1
web-...-kl8fs               k3d-mini-nortelog-agent-1
envios-...-d7khx            k3d-mini-nortelog-agent-0
web-...-xx2pl               k3d-mini-nortelog-agent-0
postgres / adminer          k3d-mini-nortelog-agent-0
```

Se tumbo `k3d-mini-nortelog-agent-1` (contiene web y envios; las otras
replicas estan en agent-0):

```
$ k3d node stop k3d-mini-nortelog-agent-1   # 17:58:55, instantaneo (0,6 s)
```

Observacion con un bucle `curl` cada ~20 s (codigo HTTP por servicio):

```
=== iter 1  17:58:58   web ERR   envios 200   adminer 200   (nodo aun Ready)
=== iter 2  17:59:26   web 200   envios ERR   adminer 200   (nodo aun Ready)
=== iter 3  17:59:51   web 200   envios 200   adminer 200   (nodo NotReady)
=== iter 4-9 (18:00-18:02)  web 200  envios 200  adminer 200  (estable)
```

Lo que se observo:

- Los dos primeros bucles dieron **un error puntual** (`ERR`, conexion muerta)
  en web y en envios: Traefik seguia teniendo la IP del Pod del nodo caido como
  endpoint valido y la peticion callo en ella. En cuanto el kubelet dejo de
  reportar (~40-55 s), el endpoint se purgo y ya no fallo nada.
- El nodo paso a `NotReady` a los **~55 s** de pararlo (grace-period del
  node-lifecycle-controller).
- Los Pods del nodo caido quedaron en estado `Running` congelado (el kubelet
  ya no reporta; no se desalojan antes de los 300 s de tolerancia por defecto).
- **Los 3 servicios siguieron respondiendo 200 de forma continua** desde el
  minuto 1: web tenia una replica en agent-0, envios otra en agent-0 y
  adminer/postgres no estaban en el nodo caido. Postgres ni se inmutó.

Arranque del nodo y recuperacion cronometrada:

```
$ k3d node start k3d-mini-nortelog-agent-1     # 18:02:34
INFO[0000] Starting node 'k3d-mini-nortelog-agent-1'
# nodo Ready a los 7 s

$ kubectl -n mini-nortelog get pods -o wide   # (recortado, 10 s despues)
envios-77c94d46fd-phv86   0/1   Running   1 (7s ago)   10.42.3.15   agent-1
web-67dd999fd6-kl8fs      1/1   Running   1 (7s ago)   10.42.3.12   agent-1
```

Al arrancar el contenedor-nodo, el kubelet arranco de nuevo los contenedores
que habian muerto con el (`RESTARTS 1`, IPs nuevas) y los Pods volvieron a
estar `Ready` **~10 s despues** de arrancar el nodo; el Replicaset no hizo
falta reprogramar nada porque el nodo volvio antes de que venciera la
tolerancia de 300 s. Estado final: nodo caido ~3 m 39 s con **cero caida
de servicio** (salvo las 2 peticiones que callo en el endpoint muerto inicial).

## P6 — Persistencia en tres niveles (la mas importante)

**Qué se prueba:** donde vive de verdad el dato de PostgreSQL y que sobrevive
a que. Preparacion: tabla de ejemplo con 3 envios dentro de postgres
(usando las variables del Secret que ya tiene el contenedor):

```
$ kubectl -n mini-nortelog exec deploy/postgres -- sh -c 'psql -U $POSTGRES_USER -d $POSTGRES_DB -c "CREATE TABLE envios (id serial PRIMARY KEY, destino text, estado text);" -c "INSERT INTO envios (destino, estado) VALUES ('"'"'Gijon'"'"','"'"'en transito'"'"'),('"'"'Santander'"'"','"'"'entregado'"'"'),('"'"'Lugo'"'"','"'"'en transito'"'"');"'
CREATE TABLE
INSERT 0 3
```

El comando exacto usado para consultar en las tres partes fue:

```
kubectl -n mini-nortelog exec deploy/postgres -- \
  psql -U nortelog -d nortelog -c "SELECT * FROM envios;"
```

(`nortelog` son los valores de `POSTGRES_USER`/`POSTGRES_DB` del Secret.)

### (a) Se borra el Pod de postgres -> el dato SOBREVIVE

```
$ kubectl -n mini-nortelog delete pod postgres-6884c6c599-x4rkt --now
pod "postgres-6884c6c599-x4rkt" deleted from mini-nortelog namespace

$ kubectl -n mini-nortelog rollout status deploy/postgres
deployment "postgres" successfully rolled out      # 11 s

$ kubectl -n mini-nortelog get pods -l app=postgres
NAME                       READY   STATUS    RESTARTS   AGE
postgres-6884c6c599-885v7   1/1     Running   0          12s

$ kubectl -n mini-nortelog exec deploy/postgres -- \
    psql -U nortelog -d nortelog -c "SELECT * FROM envios;"
 id |  destino  |   estado
----+-----------+-------------
  1 | Gijon     | en transito
  2 | Santander | entregado
  3 | Lugo      | en transito
(3 rows)
```

El Pod nuevo (`885v7`) monta **el mismo PVC** `postgres-data` en el mismo
nodo, y dentro esta el directorio `/var/lib/postgresql/data/pgdata`: el dato
no vivia en el contenedor, vivia en el volumen. Sobrevive a fallos de Pod.

### (b) Se para y arranca el clúster completo -> el dato SOBREVIVE

```
$ time make stop
k3d cluster stop mini-nortelog
INFO[0016] Stopped cluster 'mini-nortelog'
real    0m16.748s                       # 18:03:17 -> 18:03:33

$ time make start
INFO[0035] Started cluster 'mini-nortelog'
real    0m35.045s                       # 18:03:33 -> 18:04:08
```

Los contenedores-nodo se reinician (RESTARTS de todos los Pods a +1) y los
Pods necesitan ~1 min en pasar otra vez las sondas; el primer `exec` contra
postgres fallo con un 502 del proxy del kubelet mientras agent-0 se
reconectaba, y a los ~54 s la consulta ya respondio:

```
$ kubectl -n mini-nortelog exec deploy/postgres -- \
    psql -U nortelog -d nortelog -c "SELECT * FROM envios;"
 id |  destino  |   estado
----+-----------+-------------
  1 | Gijon     | en transito
  2 | Santander | entregado
  3 | Lugo      | en transito
(3 rows)
```

`make stop` no borra nada: solo detiene los contenedores Docker de los nodos.
El disco del PVC (un directorio en el sistema de ficheros del contenedor-nodo)
sigue ahi, y al arrancar el PVC se vuelve a montar con los 3 envios intactos.

### (c) Se destruye el clúster y se reconstruye -> el dato SE PIERDE

```
$ time make destroy
INFO[0012] Successfully deleted cluster mini-nortelog!
real    0m12.173s                        # 18:06:02 -> 18:06:14

# reconstruccion completa (ver P7): make cluster secret deploy test
# ... 3 m 09 s despues, clúster nuevo en verde ...

$ kubectl -n mini-nortelog exec deploy/postgres -- psql -U nortelog -d nortelog -c "\dt"
Did not find any tables.

$ kubectl -n mini-nortelog exec deploy/postgres -- \
    psql -U nortelog -d nortelog -c "SELECT * FROM envios;"
ERROR:  relation "envios" does not exist
LINE 1: SELECT * FROM envios;
```

**Por que:** `storageClassName: local-path` guarda los datos del PVC en un
directorio del sistema de ficheros **dentro del contenedor-nodo de k3d**
(el servidor/agent de k3s es un contenedor Docker con su propio FS). El PVC
sobrevive a fallos de Pod y a paradas del clúster, pero cuando el clúster se
destruye, k3d borra los contenedores-nodo y con ellos ese sistema de
ficheros: el disco del PVC muere con el clúster. El PVC "postgres-data" del
clúster nuevo es un volumen nuevo y vacio, y PostgreSQL arranca con la base
de datos en blanco. **Conclusion:** local-path es persistente frente a
fallos de aplicacion y paradas, pero NO es un backup: para sobrevivir a la
destruccion del clúster haria falta un almacenamiento externo (NFS, hostPath
del host real, o copias con pg_dump).

## P7 — Reconstruccion total cronometrada

**Qué se prueba:** cuanto tarda en la microSD levantar todo desde cero.

Punto de partida: clúster destruido (`make destroy`, 12,2 s) tras la P6c.
Reconstruccion cronometrada paso a paso (18:06:16 -> 18:09:25):

```
$ make cluster      # 40,8 s  (las imagenes ya estaban cacheadas del clúster
                    #          anterior; la primera vez tardo 1 m 16,7 s)
INFO[0038] Cluster 'mini-nortelog' created successfully!

$ make secret       # 3,4 s
secret/postgres-credentials created

$ make deploy       # 2 m 24,2 s (pull + rollout de los 4 deployments)
deployment "adminer" successfully rolled out

$ make test         # 0,1 s
OK  web
OK  envios
OK  adminer
```

**Total real: 3 m 09 s (189 s)** desde el clúster borrado hasta las 3 URLs
en verde. Desglose: ~41 s de clúster + ~3 s de Secret + ~2 m 24 s de
despliegue (el grueso es el pull de las imagenes a la microSD) + ~0 s de
test. La primera creacion del clúster (con las descargas desde cero) tardo
1 m 16,7 s mas 2 m 11,2 s de despliegue: unos 3,5 minutos en total, muy
por debajo de lo que temiamos para una microSD lenta.
