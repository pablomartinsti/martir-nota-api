#!/usr/bin/env bash
set -euo pipefail
umask 077

image="${1:-${SSH_ORIGINAL_COMMAND:-}}"
if [[ ! "$image" =~ ^ghcr\.io/pablomartinsti/martir-nota-api@sha256:[0-9a-f]{64}$ ]]; then
  printf 'Imagem de deploy invalida.\n' >&2
  exit 64
fi

cd /opt/api-nota-fiscal
exec 9>/run/lock/martir-nota-api-deploy.lock
flock -w 120 9

IFS= read -r registry_user
IFS= read -r registry_token
registry_config="$(mktemp -d /tmp/martir-registry.XXXXXX)"
trap 'rm -rf -- "$registry_config"' EXIT
printf '%s' "$registry_token" |
  docker --config "$registry_config" login ghcr.io --username "$registry_user" --password-stdin
unset registry_token
docker --config "$registry_config" pull "$image"

previous_image="$(docker inspect --format '{{.Image}}' api-nota-fiscal)"
docker image tag "$previous_image" api-nota-fiscal-rollback:before-deploy

start_api() {
  NFSE_DEPLOY_IMAGE="$1" docker compose \
    -f docker-compose.prod.yml -f docker-compose.deploy.yml \
    up -d --no-build --no-deps --wait --wait-timeout 120 api
}

if start_api "$image" &&
  curl --fail --silent --show-error --max-time 10 http://127.0.0.1:3333/health; then
  printf 'NFSE_DEPLOY_IMAGE=%s\n' "$image" > .env.deploy.tmp
  mv .env.deploy.tmp .env.deploy
  printf '\nDeploy concluido e API saudavel.\n'
else
  printf 'Falha no deploy. Restaurando a imagem anterior.\n' >&2
  start_api "$previous_image"
  exit 1
fi
