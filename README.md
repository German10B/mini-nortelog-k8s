# mini-nortelog-k8s

[![ci](https://github.com/German10B/mini-nortelog-k8s/actions/workflows/ci.yml/badge.svg)](https://github.com/German10B/mini-nortelog-k8s/actions/workflows/ci.yml)

Mini-Nortelog despliega en un clúster local de Kubernetes (k3d)
la web corporativa, el seguimiento de envíos, la base de datos
PostgreSQL y su administración con Adminer de una empresa
ficticia, NorteLog, publicada con un Ingress de Traefik.

README provisional hasta la v1.0.0: la documentación completa
(arquitectura, pruebas y runbook) llega con la release final.

## Cómo levantarlo

Requisitos: Docker, k3d y kubectl.

    cp .env.example .env
    make cluster secret deploy test

URLs (los navegadores resuelven `*.localhost` a tu propio equipo):

- http://web.nortelog.localhost:8080
- http://envios.nortelog.localhost:8080
- http://adminer.nortelog.localhost:8080
