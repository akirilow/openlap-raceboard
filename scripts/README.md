# Deployment

`deploy.sh` deploys the current `origin/master` on the server.

## Requirements

- A checkout on branch `master` without local changes
- A `docker-compose.prod.yml` in the project directory. It is specific to the
  server and not part of the repository.
- A running (or stopped) container of the service, which is kept for rollback.
  Do the first start manually with Docker Compose.

## Usage

```bash
./scripts/deploy.sh
```

| Option / variable | Effect |
|---|---|
| `--force` | deploy with less than 8 GB of free disk space |
| `DEPLOY_COMPOSE_FILE` | use another Compose file |
| `SERVICE` | service to deploy, if the Compose file has several |
| `START_TIMEOUT` | seconds to wait for the start page (default 60) |

The script tags the running image, pulls with `--ff-only`, builds with
`--pull`, recreates the container, verifies that it uses the new image and
requests the start page inside the container. It exits non-zero if any of
these steps fails. It does not check the reverse proxy, so open the app in a
browser afterwards.

If the image of the running container is no longer available, the container
itself is saved as the rollback image.

It keeps the last 5 rollback tags of this image and does not prune anything
else. The Docker build cache therefore grows over time.

Aborted runs also create a rollback tag, so after several failed attempts the
last good image can drop out of the 5 that are kept: after a failure, use the
rollback command first, before running the script again.

## Rollback

Nothing is rolled back automatically. List the available images and start an
older one, replacing the placeholders:

```bash
docker compose -f docker-compose.prod.yml config --images   # <image>
docker image ls <image>                                     # <rollback-tag>
docker tag <image>:<rollback-tag> <image>
docker compose -f docker-compose.prod.yml up -d --no-build --force-recreate
```

The checkout stays at the newer commit, so the next run of `deploy.sh` builds
the newer code again.
