#!/usr/bin/env bash
# Lance les microservices en local avec les images GHCR.
#   ./up-local.sh                 -> tous
#   ./up-local.sh users commande  -> seulement ceux-là
set -euo pipefail
cd "$(dirname "$0")"

SERVICES=(users fidelity statistiques commande catalogue front gateway)
if [ $# -gt 0 ]; then SERVICES=("$@"); fi

# Si une image n'existe pas en arm64, on prend la version amd64
compose_up() {
  local s=$1; shift
  if docker compose "$@" pull; then
    docker compose "$@" up -d
  elif [[ "$(uname -m)" == "arm64" || "$(uname -m)" == "aarch64" ]]; then
    echo "   Pas d'image arm64 pour $s : utilisation de l'image amd64 (émulation)"
    DOCKER_DEFAULT_PLATFORM=linux/amd64 docker compose "$@" pull
    DOCKER_DEFAULT_PLATFORM=linux/amd64 docker compose "$@" up -d
  else
    return 1
  fi
}

docker network inspect network-mss >/dev/null 2>&1 || docker network create network-mss

for s in "${SERVICES[@]}"; do
  if [ ! -f "$s/.env" ]; then
    echo "Fichier $s/.env manquant : cp $s/.env.example $s/.env" >&2
    exit 1
  fi
  echo "==> $s"
  compose_up "$s" -f "$s/docker-compose.yml" -f "$s/compose.local.yaml"
done
