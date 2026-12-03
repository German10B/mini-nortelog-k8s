# Makefile de Mini-Nortelog: ciclo de vida completo del proyecto.
# Arranque total:  cp .env.example .env && make cluster secret deploy test

CLUSTER := mini-nortelog
NAMESPACE := mini-nortelog

.DEFAULT_GOAL := help

.PHONY: help cluster secret deploy test images stop start destroy

help: ## Muestra esta ayuda
	@awk 'BEGIN {FS = ":.*?## "} /^[a-zA-Z_-]+:.*?## / {printf "  \033[36m%-8s\033[0m %s\n", $$1, $$2}' $(MAKEFILE_LIST)

cluster: ## Crea el cluster k3d desde k3d/cluster.yaml
	k3d cluster create --config k3d/cluster.yaml

secret: ## Crea el Secret de PostgreSQL a partir del .env
	kubectl apply -f k8s/namespace.yaml
	kubectl -n $(NAMESPACE) create secret generic postgres-credentials --from-env-file=.env --dry-run=client -o yaml | kubectl apply -f -

deploy: ## Despliega todo y espera a que este listo
	kubectl apply -k k8s/
	kubectl -n $(NAMESPACE) rollout status deploy/web
	kubectl -n $(NAMESPACE) rollout status deploy/envios
	kubectl -n $(NAMESPACE) rollout status deploy/postgres
	kubectl -n $(NAMESPACE) rollout status deploy/adminer

# Los reintentos cubren los segundos en que Traefik asienta el Ingress justo tras el despliegue.
test: ## Comprueba que las 3 URLs responden
	curl -fsS --retry 5 --retry-connrefused --retry-all-errors -H "Host: web.nortelog.localhost" http://localhost:8080 > /dev/null && echo "OK  web"
	curl -fsS --retry 5 --retry-connrefused --retry-all-errors -H "Host: envios.nortelog.localhost" http://localhost:8080 > /dev/null && echo "OK  envios"
	curl -fsS --retry 5 --retry-connrefused --retry-all-errors -H "Host: adminer.nortelog.localhost" http://localhost:8080 > /dev/null && echo "OK  adminer"

images: ## Descarga las imagenes y las importa al cluster
	docker pull nginx:1.31.10-alpine
	docker pull traefik/whoami:v1.12.0
	docker pull postgres:18.7-alpine
	docker pull adminer:6.3.1
	k3d image import nginx:1.31.10-alpine traefik/whoami:v1.12.0 postgres:18.7-alpine adminer:6.3.1 -c $(CLUSTER)

stop: ## Para el cluster sin borrarlo (libera RAM)
	k3d cluster stop $(CLUSTER)

start: ## Arranca un cluster que estaba parado
	k3d cluster start $(CLUSTER)

destroy: ## Borra el cluster completo
	k3d cluster delete $(CLUSTER)
