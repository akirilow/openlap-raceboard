#!/usr/bin/env bash
# Deploys the current origin/master on the server.
# Usage: ./scripts/deploy.sh [--force]
#
#   --force   deploy even with less than 8 GB of free disk space
#
# Variables:
#   DEPLOY_COMPOSE_FILE  Compose file (default: docker-compose.prod.yml)
#   SERVICE              service to deploy (only needed if there are several)
#   START_TIMEOUT        seconds to wait for the start page (default: 60)
#
# The server is shared with other services. Only the rollback tags of this
# image are removed. Never add `docker system prune`, `docker image prune`,
# `docker builder prune`, `docker volume prune` or `docker rmi -f`.
set -euo pipefail

COMPOSE_PATH="${DEPLOY_COMPOSE_FILE:-docker-compose.prod.yml}"
START_TIMEOUT="${START_TIMEOUT:-60}"
BRANCH="master"
MIN_FREE_GB=8
KEEP_ROLLBACK_TAGS=5

step() { printf '\n==> %s\n' "$*"; }
warn() { printf 'WARNING: %s\n' "$*" >&2; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

compose() { docker compose -f "$COMPOSE_PATH" "$@"; }

check_free_space() {
  local force="$1" dir kb=""

  step "Checking free disk space"
  if dir="$(docker info -f '{{.DockerRootDir}}')"; then
    kb="$(df -Pk "$dir" | awk 'NR == 2 { print $4 }')" || kb=""
  fi
  if ! [[ "$kb" =~ ^[0-9]+$ ]]; then
    [ "$force" = 1 ] || die "Cannot determine free disk space, nothing deployed (--force to override)"
    warn "Cannot determine free disk space, continuing because of --force"
    return 0
  fi
  echo "$((kb / 1024 / 1024)) GB free"
  [ "$kb" -lt $((MIN_FREE_GB * 1024 * 1024)) ] || return 0
  [ "$force" = 1 ] || die "Less than ${MIN_FREE_GB} GB free, nothing deployed (--force to override)"
  warn "Continuing with less than ${MIN_FREE_GB} GB free because of --force"
}

# ID of the service's container, including a stopped one
container_id() {
  local id
  id="$(compose ps -a -q "$SERVICE")" && [ -n "$id" ] && printf '%s\n' "$id"
}

# Does the service's container use the image with this ID?
runs_image() {
  local cid actual
  cid="$(container_id)" \
    && actual="$(docker inspect -f '{{.Image}}' "$cid")" \
    && [ "$actual" = "$1" ]
}

# Waits until the container is running and serves the start page with HTTP 200
start_page_ok() {
  local cid state code="" deadline=$((SECONDS + START_TIMEOUT))

  while true; do
    if cid="$(container_id)"; then
      state="$(docker inspect -f '{{.State.Status}}' "$cid")" || state="unknown"
      if [ "$state" = "running" ]; then
        # wget prints the response headers to stderr
        code="$(docker exec "$cid" wget -S -q -T 5 -O /dev/null http://127.0.0.1/ 2>&1 \
          | awk '$1 ~ /^HTTP\// { c = $2 } END { print c }')" || true
        if [ "$code" = "200" ]; then
          echo "Container running, start page: HTTP 200"
          return 0
        fi
      fi
    fi
    [ "$SECONDS" -lt "$deadline" ] || break
    sleep 2
  done
  warn "Container state: ${state:-missing}, start page: HTTP ${code:-no response}"
  return 1
}

fail_after_start() {
  local rollback_ref="$1" image="$2" reason="$3" cid

  printf '\nERROR: %s\n' "$reason" >&2
  if cid="$(container_id)"; then
    printf '\nLast log lines:\n' >&2
    docker logs --tail 30 "$cid" >&2 || true
  fi
  cat >&2 <<EOT

Nothing was rolled back automatically. To start the previous image again:

  docker tag ${rollback_ref} ${image}
  docker compose -f ${COMPOSE_PATH} up -d --no-build --force-recreate ${SERVICE}
EOT
  exit 1
}

# Keeps the newest KEEP_ROLLBACK_TAGS rollback tags of this image. Removes
# tags only, without force. A failure here does not fail the deployment.
remove_old_rollback_tags() {
  local repo="$1" tags tag

  tags="$(docker image ls --format '{{.Tag}}' "$repo")" \
    || { warn "Cannot list image tags, nothing removed"; return 0; }
  tags="$(printf '%s\n' "$tags" | grep -E '^rollback-[0-9]{8}-[0-9]{6}$' \
    | sort -r | tail -n +$((KEEP_ROLLBACK_TAGS + 1)) || true)"
  for tag in $tags; do
    docker rmi "${repo}:${tag}" || warn "Could not remove ${repo}:${tag}"
  done
}

# Everything runs in main so that bash has read the whole file
# before git pull possibly replaces it.
main() {
  local force=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --force) force=1 ;;
      *) die "Usage: $0 [--force]" ;;
    esac
    shift
  done

  cd "$(dirname "${BASH_SOURCE[0]}")/.."

  step "Checking the checkout"
  [ -f "$COMPOSE_PATH" ] || die "$COMPOSE_PATH not found in the project directory"
  [ "$(git branch --show-current)" = "$BRANCH" ] || die "Not on branch $BRANCH"
  local changes
  changes="$(git status --porcelain)" || die "git status failed"
  [ -z "$changes" ] || die "Local changes in the checkout, see git status"

  local services
  services="$(compose config --services)" || die "Cannot read $COMPOSE_PATH"
  if [ -z "${SERVICE:-}" ]; then
    [ "$(printf '%s\n' "$services" | wc -l)" -eq 1 ] \
      || die "$COMPOSE_PATH has several services, set SERVICE"
    SERVICE="$services"
  fi

  check_free_space "$force"

  step "Tagging the running image for rollback"
  local cid running image repo rollback_ref
  cid="$(container_id)" || die "No container for service $SERVICE, nothing deployed"
  running="$(docker inspect -f '{{.Image}}' "$cid")" \
    || die "Cannot read the running image, nothing deployed"
  image="$(compose config --images "$SERVICE")" && [ -n "$image" ] \
    || die "Cannot read the image name, nothing deployed"
  # Remove a tag from the image name, but not a registry port
  repo="$image"
  if [[ "${repo##*/}" == *:* ]]; then repo="${repo%:*}"; fi
  rollback_ref="${repo}:rollback-$(date +%Y%m%d-%H%M%S)"
  # With the containerd image store the image of a running container can be gone,
  # for example after a build without recreating it. Save the container instead.
  if ! docker tag "$running" "$rollback_ref"; then
    warn "The running image cannot be tagged, saving the container as an image"
    docker commit "$cid" "$rollback_ref" >/dev/null \
      || die "Cannot save the running container, nothing deployed"
  fi
  echo "$rollback_ref"

  step "Updating $BRANCH"
  git pull --ff-only origin "$BRANCH" || die "git pull failed, running container unchanged"

  step "Building the image"
  compose build --pull "$SERVICE" || die "Build failed, running container unchanged"
  local built_id
  image="$(compose config --images "$SERVICE")" \
    && built_id="$(docker image inspect -f '{{.Id}}' "$image")" \
    || die "Cannot read the built image, running container unchanged"

  # Always recreate: with the containerd image store "up -d" can leave
  # the old container running
  step "Starting the new container"
  compose up -d --no-build --force-recreate "$SERVICE" \
    || fail_after_start "$rollback_ref" "$image" "docker compose up failed"

  step "Comparing image IDs"
  if ! runs_image "$built_id"; then
    warn "Container does not use the built image, trying once more"
    compose up -d --no-build --force-recreate "$SERVICE" \
      || fail_after_start "$rollback_ref" "$image" "docker compose up failed"
    runs_image "$built_id" \
      || fail_after_start "$rollback_ref" "$image" "Container does not use the built image (${built_id})"
  fi
  echo "$built_id"

  step "Checking the start page (up to ${START_TIMEOUT}s)"
  start_page_ok \
    || fail_after_start "$rollback_ref" "$image" "The start page check failed"

  # The deployment has succeeded, cleaning up must not change that
  step "Removing old rollback tags (keeping ${KEEP_ROLLBACK_TAGS})"
  remove_old_rollback_tags "$repo"

  step "Deployed $(git log -1 --format='%h %s')"
  compose ps "$SERVICE" || warn "Cannot read the container status"
}

main "$@"; exit
