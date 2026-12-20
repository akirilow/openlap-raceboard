RaceBoard fork changelog
========================

Releases of this fork are tagged `raceboard-X.Y.Z`. The upstream
changelog is in [CHANGELOG.md](CHANGELOG.md). The entries 2.7.0 and
2.7.1 below belong to this fork and are unrelated to the upstream
releases of the same name.


raceboard-1.0.0 2026-12-20
--------------------------

Based on tkem/openlap v2.6.0 plus selected later fixes.

- Tuning: changes for several drivers in quick succession are no longer lost.

- Tuning: disable the fuel setting for drivers 5 and 6, with an explanation.

- Leaderboard: slightly wider columns.

- Update Angular to 20.3.36 and other dependencies without major upgrades.

- Docker: build on Node 24, pin nginx to 1.30-alpine.

- nginx: add basic security headers, hide the version, serve the web app manifest with the correct content type.

- Compose: variable-based network configuration.

- Add a deploy script with a rollback tag and image verification.


2.7.1 2026-04-20
----------------

- Fix RaceBoard: configure Traefik labels for HTTPS with certresolver and docker network variable.


2.7.0 2026-04-19
----------------

- Add RaceBoard integration: send best lap times via HTTP POST.

- Add RaceBoard URL setting in settings page.

- Add Docker setup with Traefik support.


