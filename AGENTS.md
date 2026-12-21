# AGENTS.md

This file provides guidance to AI agents when working with code in this repository.

## Project Overview

This project provides MariaDB and MySQL Docker images for Drupal that capture database data as Docker layers. Unlike traditional database containers that use volumes, these images store database files in a non-volume location (`/home/db-data`) allowing the entire database to be captured, stored, and distributed as a Docker image.

| Engine | Directory | Image | Base image | Seed script |
|---|---|---|---|---|
| MariaDB 10.11 | `mariadb/` | `drevops/db-data-mariadb-10.11` | `uselagoon/mariadb-10.11-drupal` | `mariadb/seed.mariadb.sh` |
| MySQL 8.4 | `mysql/` | `drevops/db-data-mysql-8.4` | `uselagoon/mysql-8.4` | `mysql/seed.mysql.sh` |

Each release and canary build pushes both images to Docker Hub and to GHCR as `ghcr.io/<owner>/<image>` (`ghcr.io/drevops/db-data-mariadb-10.11`, `ghcr.io/drevops/db-data-mysql-8.4`), from 1 build with 1 digest.

Until 1 March 2027, each release and canary build also pushes the MariaDB image to `drevops/mariadb-drupal-data` (Docker Hub only), and each release uploads `seed.mariadb.sh` as `seed.sh`.

**Key Innovation**: Database files are stored as Docker layers rather than volumes, enabling instant database availability without time-consuming imports.

## Architecture

### Core Components

1. **mariadb/10.11.Dockerfile** - Extends `uselagoon/mariadb-10.11-drupal` base image:
   - Sets custom data directory via `MARIADB_DATA_DIR=/home/db-data` (not a volume)
   - Replaces entrypoint script to support custom data directory
   - Overrides CMD to use `--datadir=/home/db-data`

2. **mariadb/entrypoint.bash** - Modified from [upstream](https://github.com/uselagoon/lagoon-images/blob/main/images/mariadb/entrypoints/9999-mariadb-init.10.bash):
   - Supports `MARIADB_DATA_DIR` environment variable
   - Handles database initialization in custom location
   - Supports `MARIADB_COPY_DATA_DIR_SOURCE` for pre-filling data
   - Includes `MARIADB_FORCE_UPGRADE` flag for forcing upgrades, with `FORCE_MYSQL_UPGRADE` as a deprecated alias

3. **mysql/8.4.Dockerfile** - Extends `uselagoon/mysql-8.4` base image:
   - Sets custom data directory via `MYSQL_DATA_DIR=/home/db-data` (not a volume); the upstream entrypoint supports it as is
   - Sets the `drupal` database, user and password, because upstream has no Drupal variant
   - Turns off binary logging via `mysql/disable-binlog.cnf`, because the binary log doubles the size of the captured data

4. **mariadb/seed.mariadb.sh** and **mysql/seed.mysql.sh** - 3-stage database seeding scripts. They're standalone copies, because consumers download a single file, so apply a shared change to both:
   - **Stage 1**: Import SQL dump into temporary container and extract database files
   - **Stage 2**: Build new image with extracted database files using `docker buildx`
   - **Stage 3**: Pull the pushed image and verify database exists in it, because a build that pushes doesn't always update the local image with that tag
   - Takes the destination image from `DESTINATION_IMAGE`, then the deprecated `DST_IMAGE` alias, then the second argument
   - Tags an untagged destination `latest`, looking for the tag only in the last path component so a registry port isn't read as one
   - Ends by printing the Docker Hub tags page for a Docker Hub destination (with or without a `docker.io/` prefix), or the pushed reference for any other registry; a first path component with a `.`, a `:` or an uppercase letter, or `localhost`, is a registry host, as in Docker's reference parsing
   - When `SANITIZE_PROCEED` is `1` (default `0`; `true` leaves it off), runs the SQL queries from `SANITIZE_FILE` (default `./scripts/sanitize.sql`) in a separate container and imports that container's export into the captured one; a failing query, or a dump or query that changes accounts, grants or other tables in the `mysql` system database, stops seeding before Stage 2
   - Builds images for `DOCKER_DEFAULT_PLATFORM` when it's set, otherwise for the host platform; multi-platform builds (linux/amd64, linux/arm64) are opt-in via `DESTINATION_PLATFORMS`
   - Spreads the database files across image layers, largest first, each into the layer with the fewest bytes so far. `DB_LAYERS` is `auto` (1 layer per `DB_LAYER_SIZE` bytes, default 512 MiB, from 1 to 8 layers) or a number from 1 to 64
   - Stops the database server with `docker stop -t 600` before the copy, so every change is in the data files and the image starts without crash recovery
   - Copies the data directory to `TMP_STRUCTURE_DIR/layer-1`, which keeps every directory; files moved to other layers go to `layer-2` onward
   - Sets group 0 permissions on the host and copies each layer with `COPY --chown=mysql:0`; a `RUN` that changes permissions after the `COPY` would store every file twice
   - Uses `docker buildx` to push directly to registry during build
   - Prints each step as a `[TASK]` in the imperative, closed by 1 `[ OK ]` in the past tense or 1 `[FAIL]`; `[INFO]` marks the start of each stage and the end of seeding, and `note` lines add detail inside a task. Each task checks its own commands and prints its `[FAIL]` before it exits, so add the `[ OK ]` and `[FAIL]` lines with any new task
   - Writes the output of `docker pull`, `mysql_upgrade` and the `mysql` client to log files in `LOG_DIR`, shown when seeding fails or as it runs with `LOG_IS_VERBOSE`; `docker buildx` progress stays on screen
   - `seed.mysql.sh` differs from `seed.mariadb.sh` in these ways: the port check uses Bash's `/dev/tcp` because the image has no `nc`; the system table check reads `performance_schema`; the checksums cover MySQL's account tables and a `NULL` checksum stops seeding; there's no `mysql_upgrade` step, because the server upgrades on start

### Important Patterns

- Database files must be in `/home/db-data` (not `/var/lib/mysql`)
- Upstream base image versions follow the [uselagoon/mariadb-10.11-drupal tags](https://hub.docker.com/r/uselagoon/mariadb-10.11-drupal/tags) and [uselagoon/mysql-8.4 tags](https://hub.docker.com/r/uselagoon/mysql-8.4/tags)
- Each engine has its own directory, with the engine version in the Dockerfile name; release assets are flat, so the seed scripts keep the engine in their file name
- The MariaDB entrypoint script is minimally modified for easy upstream updates
- Containers typically run as user `1000` (not `mysql`) in production
- Sanitization must not run in the captured container: InnoDB's redo log keeps the replaced values, and the redo log is captured with the data files

## Development Commands

### Testing

Run all BATS tests:

```bash
npm --prefix tests/bats ci --ignore-scripts
tests/bats/node_modules/.bin/bats tests/bats
```

Run specific BATS test file:

```bash
tests/bats/node_modules/.bin/bats tests/bats/image.mariadb.bats --tap
tests/bats/node_modules/.bin/bats tests/bats/image.mysql.bats --tap
tests/bats/node_modules/.bin/bats tests/bats/seed.mariadb.bats --tap
tests/bats/node_modules/.bin/bats tests/bats/seed.mysql.bats --tap
tests/bats/node_modules/.bin/bats tests/bats/seed-surface.bats --tap
tests/bats/node_modules/.bin/bats tests/bats/helper.bats --tap
```

BATS test conventions:

- Tests in `tests/bats/` with `.bats` extension
- Each engine has its own `image.<engine>.bats` and `seed.<engine>.bats`, so apply a shared change to both
- `seed-surface.bats` requires both seed scripts to read the same variables, because the 2 engines share 1 public surface
- `TEST_DOCKER_REPOSITORY` selects the repository the seeding tests push to (default `drevops/db-data-test`)
- Helper functions in `tests/bats/_helper.bash`
- Coverage exclusions: `# LCOV_EXCL_START` / `# LCOV_EXCL_STOP` (the region markers kcov recognizes)

Run Goss tests (structural tests):

```bash
docker build -t gosstestorg/gosstestimage:goss-test-tag -f mariadb/10.11.Dockerfile mariadb
GOSS_FILES_PATH=tests/dgoss/mariadb dgoss run -i gosstestorg/gosstestimage:goss-test-tag

docker build -t gosstestorg/gosstestimage:goss-test-tag -f mysql/8.4.Dockerfile mysql
GOSS_FILES_PATH=tests/dgoss/mysql dgoss run -i gosstestorg/gosstestimage:goss-test-tag
```

### Linting

Lint shell scripts:

```bash
shfmt -i 2 -ci -s -d mariadb/seed.mariadb.sh mysql/seed.mysql.sh tests/bats/*.bash tests/bats/*.bats
shellcheck mariadb/seed.mariadb.sh mysql/seed.mysql.sh tests/bats/*.bash tests/bats/*.bats
```

### Building and Seeding

Build images locally:

```bash
docker build -t drevops/db-data-mariadb-10.11:local -f mariadb/10.11.Dockerfile mariadb
docker build -t drevops/db-data-mysql-8.4:local -f mysql/8.4.Dockerfile mysql
```

Seed image with database (host platform by default):

```bash
./mysql/seed.mysql.sh path/to/db.sql myorg/myimage:latest
```

Seed image with database (multi-platform):

```bash
DESTINATION_PLATFORMS=linux/amd64,linux/arm64 ./mysql/seed.mysql.sh path/to/db.sql myorg/myimage:latest
```

Seed image with a sanitized database:

```bash
SANITIZE_PROCEED=1 SANITIZE_FILE=path/to/sanitize.sql ./mysql/seed.mysql.sh path/to/db.sql myorg/myimage:latest
```

Use custom base image:

```bash
BASE_IMAGE=drevops/db-data-mysql-8.4:canary ./mysql/seed.mysql.sh path/to/db.sql myorg/myimage:latest
```

`./mariadb/seed.mariadb.sh` takes the same arguments and variables.

### Platform-specific Testing

Tests run for the host platform by default. To force a specific platform, set `DOCKER_DEFAULT_PLATFORM` (the tests derive `BUILDX_PLATFORMS` from it); forcing a foreign platform requires emulation, under which MariaDB does not start reliably:

```bash
DOCKER_DEFAULT_PLATFORM=linux/arm64 tests/bats/node_modules/.bin/bats tests/bats/image.mariadb.bats
```

## CI/CD

### Workflows

Every workflow starts from `permissions: {}` and grants each job only the permissions it needs, so give any new job its own `permissions` block. Every action is pinned to a full commit SHA, every image a workflow runs with `docker run` is pinned to a digest, and every checkout uses `persist-credentials: false`.

**test.yml** - Runs on PRs and pushes to main:
- Runs the test job for each engine on native amd64 (`ubuntu-latest`) and native arm64 (`ubuntu-24.04-arm`) runners
- Runs Goss structural tests
- Runs BATS tests, with kcov code coverage on the amd64 jobs; kcov is built from a pinned, checksummed source archive, because it has no release binaries or Ubuntu package
- Uploads coverage as an artifact and to Codecov
- Renovate doesn't track the pinned Goss and kcov versions, because a new version needs new checksums; the comment on each install step says where to find them
- Pushes `canary` tag of both images to Docker Hub and GHCR on main branch

**lint.yml** - Runs on PRs and pushes to main:
- The Lint job runs `shfmt` and `shellcheck` on the seed scripts and the BATS tests from the `mvdan/shfmt` and `koalaman/shellcheck` Docker images, each pinned to a tag and digest
- A custom regex manager in `renovate.json` updates the tag and digest of each image; it only matches `docker run ... <image>:<tag>@<digest>` on 1 line, so keep that form when editing a `docker run` command

**release-docker.yml** - Runs on a pushed bare version tag (`26.12.0` or `26.12.0-rc.1`):
- Stops unless the tag is a version and the tagged commit is on the default branch
- Builds and pushes versioned + `latest` tags of both images to Docker Hub and GHCR, with `provenance: mode=max`, an SBOM and an attestation of the pushed digest in each registry; a pre-release tag leaves `latest` alone
- Collects `seed.mariadb.sh`, `seed.mysql.sh` and a copy of `seed.mariadb.sh` named `seed.sh`, writes and checks `database-data-images-TAG.sha256`, attests the assets, adds the bundle as `database-data-images-TAG.intoto.jsonl` and verifies every asset with `gh attestation verify`
- Waits up to 10 minutes in total for unfinished Release Drafter runs, then attaches every asset to Release Drafter's draft, moving the draft to the tag when its guessed version differs; a pre-release tag gets its own draft, created as a pre-release so Release Drafter leaves it alone, and the Release Drafter draft stays for the final release
- Rewrites the notes' compare link to end at the tag and publishes the release in 1 edit; it stops when the release is already published, because an immutable release takes no new assets
- Every job has a 30-minute timeout

**draft-release-notes.yml** - Runs on pushes to main only, so a tag push doesn't start a run that retags the draft `release-docker.yml` is publishing:
- Drafts release notes using release-drafter with CalVer version when the `RELEASE_VERSION_SCHEME` variable is `calver`; the patch number is 1 above the highest existing tag for the month

**assign-author.yml** - Runs when a PR is opened or reopened:
- Assigns the PR author to the PR, skipping PRs from forks

**audit.yml** - Runs on PRs, pushes to main, weekly and on branch protection changes:
- The Audit job runs OpenSSF Scorecard (skipped on PRs) and the Security job runs CodeQL on the workflows; both upload to code scanning

### Configuration

- Multi-platform builds: `linux/amd64,linux/arm64`
- Required secrets: `DOCKER_USER` (Docker Hub username) and `DOCKER_PASS` (Docker Hub access token). Both live in the `release` environment (version tags only, with required reviewers) and the `canary` environment (`main` only), never as repository secrets. `RELEASING.md` has the setup.
- GHCR sign-in uses `GITHUB_TOKEN` through the `packages: write` permission of the test, release and canary jobs, so it needs no secret; the GHCR name is derived from the repository owner in lowercase, because `GITHUB_TOKEN` can push only to packages of the repository owner
- The seeding tests in CI push to `ghcr.io/<owner>/db-data-test`, so the test job holds no Docker Hub credential
- Optional secrets: `CODECOV_TOKEN` (the Codecov upload is skipped without it)
- Required vars: `RELEASE_VERSION_SCHEME` set to `calver`
- Optional vars: `CI_LINT_IGNORE_FAILURE`, `CI_TEST_IGNORE_FAILURE` (set to '1' to ignore failures)

## Important Notes

- Always test changes by committing first (BATS tests copy code from last commit)
- The MariaDB entrypoint script should remain minimally modified for easy upstream syncing
- When updating base image version, follow upstream versioning
- The seed scripts require being logged into Docker registry (they push during buildx)
- Tests run for the host platform unless explicitly configured otherwise
- Renovate waits 3 days after a version is published before offering it

## Releasing

`RELEASING.md` describes how to release the project: a pushed version tag starts `release-docker.yml`, which publishes the images, the seed scripts, the checksum file and the attestation bundle. When asked to release a version, follow it. Update it, and the verification steps in `SECURITY.md`, in the same change as any release workflow.

Every job that reads a release secret or pushes a release image uses the `release` environment, which only version tags can deploy to and a reviewer must approve. A job that publishes the release without a secret, such as `publish`, depends on such a job through `needs`, so it runs only after the approval. Keep it that way in any new or changed release workflow.

## Security audit

`.github/workflows/audit.yml` runs OpenSSF Scorecard and CodeQL. The results appear under **Security > Code scanning** in the GitHub repository.

## Updating from the template

This project was generated from a template and can pull the template's latest
infrastructure (CI workflows, linting and test configuration, Docker, and docs)
at any time. When you are asked to "update scaffold", fetch the updater skill
from the template repository into the local `.claude/skills/` directory, then
invoke it:

1. Create the target directory if it does not exist:

   ```bash
   mkdir -p .claude/skills/update-consumer-scaffold
   ```

2. Find the tag of the latest template release:

   ```bash
   gh release view --repo AlexSkrypnyk/scaffold --json tagName --jq .tagName
   ```

3. Download the skill of that release, with `TAG` replaced by the tag from
   step 2. A published release can't change, so the skill is the one that
   release shipped:

   ```bash
   curl -fsSL https://raw.githubusercontent.com/AlexSkrypnyk/scaffold/refs/tags/TAG/.scaffold/skills/update-consumer-scaffold/SKILL.md -o .claude/skills/update-consumer-scaffold/SKILL.md
   ```

4. Invoke the `update-consumer-scaffold` skill and follow its steps.

The skill directory is fetched on demand and is git-ignored - it is not
committed to the project.

## Configure the GitHub repository

When you are asked to configure the project's GitHub repository (settings,
labels or branch protection), run the following command in the project root:

```bash
curl -fsSL https://getscaffold.dev/install.sh | bash -s -- github
```

It needs GitHub CLI (`gh`) and a token in `SCAFFOLD_GITHUB_TOKEN`; it never
uses the logged-in `gh` account. It leaves the project files untouched. Add
`--dry-run` to print the changes without making them, and run with `--help`
for the section options.
