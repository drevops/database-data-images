<p align="center">
  <a href="" rel="noopener">
  <img width=200px height=200px src="logo.png" alt="Database Data Images logo"></a>
</p>

<h1 align="center">Database images for Drupal with the database captured as Docker layers.</h1>

<div align="center">

[![GitHub Issues](https://img.shields.io/github/issues/drevops/database-data-images.svg)](https://github.com/drevops/database-data-images/issues)
[![GitHub Pull Requests](https://img.shields.io/github/issues-pr/drevops/database-data-images.svg)](https://github.com/drevops/database-data-images/pulls)
[![Test](https://github.com/drevops/database-data-images/actions/workflows/test.yml/badge.svg)](https://github.com/drevops/database-data-images/actions/workflows/test.yml)
[![codecov](https://codecov.io/gh/drevops/database-data-images/graph/badge.svg?token=JYSIXUF6QX)](https://codecov.io/gh/drevops/database-data-images)
![GitHub release (latest by date)](https://img.shields.io/github/v/release/drevops/database-data-images)
![LICENSE](https://img.shields.io/github/license/drevops/database-data-images)
![Renovate](https://img.shields.io/badge/renovate-enabled-green?logo=renovatebot)
[![OpenSSF Scorecard](https://api.scorecard.dev/projects/github.com/drevops/database-data-images/badge)](https://scorecard.dev/viewer/?uri=github.com/drevops/database-data-images)
[![OpenSSF Best Practices](https://www.bestpractices.dev/projects/17542/badge)](https://www.bestpractices.dev/projects/17542)

[![MariaDB Docker Pulls](https://img.shields.io/docker/pulls/drevops/db-data-mariadb-10.11?logo=docker&label=mariadb%20pulls)](https://hub.docker.com/r/drevops/db-data-mariadb-10.11)
[![MySQL Docker Pulls](https://img.shields.io/docker/pulls/drevops/db-data-mysql-8.4?logo=docker&label=mysql%20pulls)](https://hub.docker.com/r/drevops/db-data-mysql-8.4)
![amd64](https://img.shields.io/badge/arch-linux%2Famd64-brightgreen)
![arm64](https://img.shields.io/badge/arch-linux%2Farm64-brightgreen)

[![Vortex Ecosystem](https://img.shields.io/badge/%F0%9F%8C%80-Vortex%20Ecosystem-2C5A68?style=for-the-badge&labelColor=65ACBC)](https://github.com/drevops/vortex)
</div>

Importing a large Drupal database can take many minutes. Every developer machine and every CI build repeats that import. These images store the database inside the image, so a new container starts with all the data in place.

## How it works

Usually, a database server uses a data directory specified as a Docker volume
that is mounted onto host: this allows retaining data after container restarts.

The images in this project use custom location `/home/db-data` (not a Docker
volume) to store expanded database files. These files then can be captured as a
Docker layer and stored as an image to docker registry.

Image consumers download the image and start containers with instantaneously
available data (no time-consuming database imports required).

Technically, the majority of the functionality relies on the upstream Lagoon images:

- The MariaDB image extends [`uselagoon/mariadb-10.11-drupal`](https://github.com/uselagoon/lagoon-images/blob/main/images/mariadb-drupal/10.11.Dockerfile). Its [entrypoint script](mariadb/entrypoint.bash) is copied from the [upstream script](https://github.com/uselagoon/lagoon-images/blob/main/images/mariadb/entrypoints/9999-mariadb-init.10.bash) and adjusted to support the custom data directory.
- The MySQL image extends [`uselagoon/mysql-8.4`](https://github.com/uselagoon/lagoon-images/blob/main/images/mysql/8.4.Dockerfile) and uses its entrypoint script as is. The image sets the `drupal` database, user and password. It also [turns off binary logging](mysql/disable-binlog.cnf) to keep the captured data small.

## Supported images

Pick the image that matches the database engine your project runs:

| Engine | Version | Docker Hub image | GitHub Container Registry image | Seed script | Architectures |
|---|---|---|---|---|---|
| MariaDB | 10.11 | [`drevops/db-data-mariadb-10.11`](https://hub.docker.com/r/drevops/db-data-mariadb-10.11) | [`ghcr.io/drevops/db-data-mariadb-10.11`](https://github.com/drevops/database-data-images/pkgs/container/db-data-mariadb-10.11) | `seed.mariadb.sh` | `linux/amd64`, `linux/arm64` |
| MySQL | 8.4 | [`drevops/db-data-mysql-8.4`](https://hub.docker.com/r/drevops/db-data-mysql-8.4) | [`ghcr.io/drevops/db-data-mysql-8.4`](https://github.com/drevops/database-data-images/pkgs/container/db-data-mysql-8.4) | `seed.mysql.sh` | `linux/amd64`, `linux/arm64` |

We release every month. Each release updates both images under the same version tag, and `latest` points to the newest release. To update, change the tag you use or seed your image again from the newest base image.

GitHub Container Registry carries both images with the same tags and digests as Docker Hub, for every release after `26.12.0`. In GitHub Actions, pull the images from GitHub Container Registry. Pulls from GitHub-hosted runners stay on GitHub's network and skip the Docker Hub rate limit.

## Move from `drevops/mariadb-drupal-data`

The `drevops/mariadb-drupal-data` image is an exact copy of `drevops/db-data-mariadb-10.11`, and the `seed.sh` release asset is an exact copy of `seed.mariadb.sh`. We publish both copies until 1 March 2027. After that date, the old image's existing tags still pull, but its `latest` and `canary` tags stop updating. The `releases/latest/download/seed.sh` URL then returns a 404.

To stay on MariaDB, replace the old names:

| Old name | New name |
|---|---|
| `drevops/mariadb-drupal-data` | `drevops/db-data-mariadb-10.11` |
| `releases/latest/download/seed.sh` | `releases/latest/download/seed.mariadb.sh` |
| `./seed.sh` | `./seed.mariadb.sh` |

Your existing data keeps working, because the new image is the same image.

To move to MySQL, seed a new image from a database dump, because MySQL can't open a MariaDB data directory:

```shell
curl -LO https://github.com/drevops/database-data-images/releases/latest/download/seed.mysql.sh
chmod +x seed.mysql.sh
./seed.mysql.sh path/to/db.sql myorg/myimage:latest
```

## Use case

Drupal website with a large database.

1. CI process builds a website overnight.
2. CI process captures the latest database as a new Docker layer in the database image.
3. CI process tags and pushes image to the Docker registry.
4. Website developers pull the latest image from the registry and build site locally.
   OR
   Subsequent CI builds pull the latest image from the registry and build site.

When required, website developers restart docker stack locally with an already
imported database, which saves a significant amount of time for database
imports.

## Seeding image with your database

The examples use `seed.mysql.sh`. For the MariaDB image, use `seed.mariadb.sh` instead.

1. Download the seed script for your engine from this repository:

```shell
curl -LO https://github.com/drevops/database-data-images/releases/latest/download/seed.mysql.sh
chmod +x seed.mysql.sh
```
2. Run the script with the path to your database dump and the image name:

```shell
./seed.mysql.sh path/to/db.sql myorg/myimage:latest

# with the destination image from the environment
DESTINATION_IMAGE=myorg/myimage:latest ./seed.mysql.sh path/to/db.sql

# to a registry other than Docker Hub
./seed.mysql.sh path/to/db.sql ghcr.io/myorg/myimage:latest

# with database sanitization using the queries from ./scripts/sanitize.sql
SANITIZE_PROCEED=1 ./seed.mysql.sh path/to/db.sql myorg/myimage:latest

# with a forced platform
DOCKER_DEFAULT_PLATFORM=linux/amd64 ./seed.mysql.sh path/to/db.sql myorg/myimage:latest

# for multi-platform image
DESTINATION_PLATFORMS=linux/amd64,linux/arm64 ./seed.mysql.sh path/to/db.sql myorg/myimage:latest

# with a custom base image (e.g., canary)
BASE_IMAGE=drevops/db-data-mysql-8.4:canary ./seed.mysql.sh path/to/db.sql myorg/myimage:latest

# with the base image from GitHub Container Registry, in GitHub Actions
BASE_IMAGE=ghcr.io/drevops/db-data-mysql-8.4:latest ./seed.mysql.sh path/to/db.sql myorg/myimage:latest
```

By default, the script builds an image for the host platform (`linux/amd64` on Intel hosts, `linux/arm64` on Apple Silicon), so importing, building, and the final test stage all run natively on the machine that invokes it. When `DOCKER_DEFAULT_PLATFORM` is set, the script builds for that platform instead, so the image matches the containers that import and test the database. Multi-platform builds are opt-in via `DESTINATION_PLATFORMS` and require a Docker buildx builder that supports them (Docker Desktop with the containerd image store, or a `docker-container` builder).

You can also set the destination image in `DESTINATION_IMAGE`, which takes precedence over the second argument. `DST_IMAGE` is a deprecated alias for it: the script accepts it with lower precedence than `DESTINATION_IMAGE` and prints a deprecation notice when it's set.

The destination image can be on any registry, like `ghcr.io/myorg/myimage:latest` or a local `localhost:5000/myorg/myimage:latest`. A destination without a tag gets `latest`. When seeding finishes, the script prints a link to the image's tags on Docker Hub, or the image reference for any other registry.

Note that you should already be logged in to the registry as the seed script will be pushing an image as a part of `docker buildx` process.

## Spread a large database across layers

The seed script stores each database file in the image once, and spreads the files across several image layers. Docker pulls up to 3 layers of an image at a time by default, so a large database pulls faster from several layers than from 1.

`DB_LAYERS` sets the number of layers:

- `auto`, the default, uses 1 layer for every `DB_LAYER_SIZE` bytes of database files, from 1 to 8 layers. `DB_LAYER_SIZE` defaults to `536870912` (512 MiB).
- A number from 1 to 64 sets the count for any database size.

```shell
# 1 layer per 512 MiB of database files, from 1 to 8 layers
./seed.mysql.sh path/to/db.sql myorg/myimage:latest

# 1 layer per 256 MiB of database files, from 1 to 8 layers
DB_LAYER_SIZE=268435456 ./seed.mysql.sh path/to/db.sql myorg/myimage:latest

# 4 layers
DB_LAYERS=4 ./seed.mysql.sh path/to/db.sql myorg/myimage:latest
```

The script places the largest files first, each in the layer with the fewest bytes so far, and prints the size of each layer. It can't split a file, so a database held mostly in 1 table gets 1 large layer. A layer that gets no files is left out of the image.

## Sanitizing the database

Set `SANITIZE_PROCEED=1`, and the seed script runs the SQL queries from `SANITIZE_FILE` against the imported database before it captures the database into the image. It's the place to replace personal data and to empty the tables developers don't need, like logs, sessions and caches:

```shell
# with the queries from ./scripts/sanitize.sql
SANITIZE_PROCEED=1 ./seed.mysql.sh path/to/db.sql myorg/myimage:latest

# with the queries from another file
SANITIZE_PROCEED=1 SANITIZE_FILE=path/to/sanitize.sql ./seed.mysql.sh path/to/db.sql myorg/myimage:latest
```

Sanitization is opt-in. `SANITIZE_PROCEED` is `0` by default, and only the value `1` turns it on: `true` or `yes` leave it off. While it's off, the image holds the database exactly as it was in the dump, and `SANITIZE_FILE` on its own changes nothing. The script prints which of the 2 it's doing before any work starts, so the CI log always shows what kind of image it pushed:

```text
Sanitization: enabled; the queries from ./scripts/sanitize.sql run before the database is captured.
```

`SANITIZE_FILE` defaults to `./scripts/sanitize.sql`, relative to the directory you run the seed script from, which is where Vortex projects keep their sanitization queries. If the file doesn't exist, seeding stops before it starts any container.

The queries run with the `mysql` client against the database the dump was imported into, so table names don't need a database prefix. The client uses `utf8mb4`, so text with emoji works without a `SET NAMES` line. If any query fails, seeding stops before the image is built, so a half-sanitized image never reaches the registry.

A file like Vortex's [`scripts/sanitize.sql`](https://github.com/drevops/vortex/blob/main/scripts/sanitize.sql) works as is. Keep in mind that Vortex runs that file after `drush sql:sanitize`, while the seed script runs only your queries, so email addresses and passwords stay as they are unless the file changes them:

```sql
-- Replace email addresses, so no message can reach a real user.
UPDATE `users_field_data` SET `mail` = CONCAT('user+', `uid`, '@localhost'), `init` = CONCAT('user+', `uid`, '@localhost') WHERE `uid` > 0;

-- Remove sessions.
TRUNCATE TABLE `sessions`;
```

### Why sanitizing takes a second import

MariaDB and MySQL keep recent changes in a redo log, and the redo log is part of the data that the seed script captures. Sanitizing the captured database in place would leave the original values readable in the image. So the seed script imports the dump and runs your queries in a separate container, exports the result, and imports that export into the container it captures, which never holds the original values.

The cost is time: the database is imported twice. The export, `.db-sanitized.sql` in the working directory, also takes up disk space while seeding runs. The seed script removes it once it's imported or when seeding fails, and won't start if a file already exists at that path, so it never deletes a file it didn't create.

The export carries your databases, not the server's own `mysql` database, where accounts, grants and time zone data live. If the dump or your queries change them, for example with `CREATE USER` or `GRANT`, seeding with sanitization stops before it builds anything, because those changes wouldn't make it into the image. Dumps made with `drush sql:dump` don't touch the `mysql` database.

The seed script doesn't change the dump file itself. If the dump mustn't leave production in the first place, sanitize it as you export it, for example with [Drush GDPR Dumper](https://github.com/robiningelbrecht/drush-gdpr-dumper) or [MTK](https://github.com/skpr/mtk).

## Forcing a database upgrade on start

This section applies to the MariaDB image. The MySQL image has no such flag, because the MySQL server upgrades its data directory when it starts.

Containers skip `mariadb-upgrade` by default, so a container started from a seeded image doesn't check every table before the server comes up. Set `MARIADB_FORCE_UPGRADE=1` when you do need the upgrade, for example when the database files came from an older MariaDB server than the one in the image:

```shell
docker run -e MARIADB_FORCE_UPGRADE=1 myorg/myimage:latest
```

The entrypoint then runs `mariadb-upgrade --force` before the server starts accepting connections. It only does this when the data directory isn't empty, as in a seeded image, so the flag has no effect on a container that's initializing an empty data directory. Only the value `1` turns it on: `true` or `yes` leave it off.

`FORCE_MYSQL_UPGRADE` is a deprecated alias for `MARIADB_FORCE_UPGRADE`: the entrypoint falls back to it when `MARIADB_FORCE_UPGRADE` is unset or empty, and prints a deprecation notice whenever it has a value.

## Contribute

[`CONTRIBUTING.md`](CONTRIBUTING.md) lists the commands that install the dependencies and run the linters and tests. [`RELEASING.md`](RELEASING.md) lists the steps to release a version.

## Security

The seed script imports your dump into containers on the Docker host it uses. It pushes the image with the registry account you're logged in with. The image holds the whole database, so anyone who can pull the image can read the data. Push it to a private repository, and remove personal data first with [sanitization](#sanitizing-the-database).

To report a vulnerability privately, follow [`SECURITY.md`](SECURITY.md). It also lists the versions that get security fixes and shows how to verify a seed script or an image.

---
_This repository was created using the [Scaffold](https://getscaffold.dev/) project template_
