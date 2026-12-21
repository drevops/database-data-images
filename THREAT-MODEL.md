# Threat model: database-data-images
<!-- threat-model-format: 1 -->

## System
This project builds MariaDB 10.11 and MySQL 8.4 Docker images for Drupal. The images keep the database files in `/home/db-data`, a non-volume path, so a seeded database ships as image layers.
Consumers pull the images from Docker Hub (`drevops/db-data-*`) and GHCR (`ghcr.io/drevops/db-data-*`). They download the seed scripts from a release and build their own seeded images, usually in their CI.
The maintainers operate the GitHub repository, its Actions workflows and the Docker Hub and GHCR namespaces.
The tests (`tests/`), the docs and the agent configuration (`.claude/`, `AGENTS.md`) stay in the repository and ship in no image or release asset.
Consumers run the images as local development and CI databases, with production data only after sanitization (assumed).

## Principals
- P1 External contributor: opens a pull request from a fork. Controls: the PR branch, its title and its body. Trusted for: nothing. The test workflow uses `pull_request`, so fork PR runs get no repository secrets.
- P2 Upstream publisher: publishes the base images (`uselagoon/*`), the GitHub Actions, the `koalaman/shellcheck` and `mvdan/shfmt` images, the Goss release, the kcov source archive, the Ubuntu packages that build kcov and the BATS npm packages. Controls: the bytes it publishes. Trusted for: the content of the version or digest that this repository pins.
- P3 Site user of a consumer: writes content that lands in the consumer's production database and so in the SQL dump. Controls: values inside the dump's rows. Trusted for: nothing.
- P4 Log reader: reads container output or CI job logs and holds no database or registry credentials (assumed). Controls: nothing. Trusted for: nothing.
- P5 Consumer operator: runs a seed script with their own dump, `SANITIZE_FILE`, environment variables and `BASE_IMAGE`, and pushes to their own registry. Controls: every input of the seed script. Trusted for: their own images and registry.
- P6 Maintainer: has write access and pushes release tags. Controls: the repository, its secrets and its variables. Trusted for: everything in this repository.

## Assets
- A1 Docker Hub credentials (`DOCKER_USER`, `DOCKER_PASS`), secrets of the `release` and `canary` environments: they push the release, `latest` and `canary` tags that consumers pull.
- A2 Published images and release assets: a tampered image or seed script runs in every consumer's CI and local environment.
- A3 Unsanitized consumer data: the dump holds the personal data of site users, and sanitization keeps it out of the captured image.
- A4 Database passwords that an operator sets in place of the public defaults.

## Wanted
- W1 Code from P1, or a tampered P2 artifact, gets A1 or another secret, or pushes to a registry. Where: S1. Why: it hands the attacker A2. (assumed)
- W2 A release publishes an image or a seed script that the release workflow didn't build from a commit on `main`, or that lacks its checksum and attestation. Where: S1. Why: consumers verify releases with them. (assumed)
- W3 With `SANITIZE_PROCEED=1`, unsanitized values from the dump reach the captured image's data files, redo log or binary log. Where: S2, S3. Why: it exposes A3. (assumed)
- W4 Data from P3 inside a dump runs a command or changes accounts during seeding. Where: S2. Why: dumps come from production. (assumed)
- W5 Passwords or dump contents reach P4 through logs, or reach other local users through files left on the seeding host, including members of the host group of `TMP_STRUCTURE_DIR` (`staff` on macOS). Where: S2, S3. Why: it exposes A3 and A4. (assumed)

## Not wanted

## Validation
- V1 A finding names the principal, the input it controls and the path from that input to the operation, with the file and line of each step.
- V2 Check a finding against the seed scripts or the images with the BATS tests (`tests/bats/node_modules/.bin/bats tests/bats`) and the Goss tests in `AGENTS.md`. The seeding tests push to `TEST_DOCKER_REPOSITORY` and need a registry login.

## Surfaces
### S1 CI and release pipeline
- paths: `.github/workflows/*.yml`, `.github/release-drafter.yml`, `.github/CODEOWNERS`, `renovate.json`
- reached by: P1, P2, P6
- input: PR branches and titles from P1; actions, the ShellCheck and shfmt images, the Goss and kcov downloads and npm packages from P2; pushes to `main` and version tags from P6. The push jobs build the image names and Dockerfile paths from literal matrix values in the workflow files, so no principal supplies them.
- invariants:
  - I1 Every workflow starts from `permissions: {}`, and each job grants only its own permissions. Enforced: `.github/workflows/*.yml` top-level and per-job `permissions`.
  - I2 Every action is pinned to a full commit SHA, every image a workflow runs with `docker run` is pinned to a digest, and every checkout sets `persist-credentials: false`. Renovate updates the `docker run` pins through the regex manager in `renovate.json`, under the same 3-day release age as the other dependencies. Enforced: `.github/workflows/*.yml` `uses:` lines and `.github/workflows/lint.yml` `docker run` lines.
  - I3 A job checks every downloaded executable, or the archive that holds it or its source, against a pinned SHA-256 before building or running it. The kcov build dependencies come from the runner's Ubuntu archive, which apt checks against its signed metadata instead. Enforced: `.github/workflows/test.yml` steps `Install Goss` and `Install kcov`.
  - I4 A release runs only for a version tag whose commit is on the default branch. Enforced: `.github/workflows/release-docker.yml` job `check-tag` (`git merge-base --is-ancestor`).
  - I5 The checksum file lists the 3 seed scripts (`seed.mariadb.sh`, `seed.mysql.sh`, `seed.sh`). `gh attestation verify` checks those scripts and the checksum file before the workflow attaches them, and accepts only an attestation signed by `release-docker.yml` from the pushed tag (`--signer-workflow`, `--source-ref`). The `.intoto.jsonl` bundle is the attestation itself and appears in neither check. Enforced: `.github/workflows/release-docker.yml` steps `Generate checksums`, `Verify checksums` and `Verify attestation`.
  - I6 GHCR pushes use `GITHUB_TOKEN` with `packages: write`. The test job pushes only to `db-data-test`, and only the release and canary jobs push the published images. Enforced: `.github/workflows/test.yml` jobs `test` and `push-canary-to-registry`, `.github/workflows/release-docker.yml`.
  - I14 Only jobs in the `release` environment (version tags, required reviewers) and the `canary` environment (`main`) read the Docker Hub credentials, and the repository holds no copy of them. Enforced: the `environment:` keys in `.github/workflows/release-docker.yml` and `.github/workflows/test.yml`, and the environments' deployment policies.
- sinks: `docker login`, `docker/build-push-action` pushes, `gh release` edits, scripts run on the runner.

### S2 Seed scripts
- paths: `mariadb/seed.mariadb.sh`, `mysql/seed.mysql.sh`
- reached by: P3 (through the dump), P5
- input: the SQL dump, `SANITIZE_FILE`, environment variables and the destination image name. `DB_LAYERS` (`auto` or 1 to 64) and `DB_LAYER_SIZE` (1 to 16 digits) are checked before they reach arithmetic or the generated Dockerfile. `DOCKER_DEFAULT_PLATFORM` sets the platform of the Stage 1 and 3 containers and, when `DESTINATION_PLATFORMS` is unset, the platform the Stage 2 `docker buildx build --platform` pushes.
- invariants:
  - I7 Sanitization queries run in a separate container, and the captured container imports only that container's export. Enforced: `mariadb/seed.mariadb.sh` and `mysql/seed.mysql.sh`, the `SANITIZE_PROCEED` block before Stage 2.
  - I8 Seeding stops when the dump or the sanitization queries change accounts, grants or other tables in the `mysql` system database, and when the checksum query fails. The MySQL script also stops on a `NULL` checksum, which MySQL returns for a missing table. Enforced: `checksum_system_tables` and `read_system_table_checksums` in both seed scripts.
  - I9 The seed script writes the sanitized export under `umask 077` and removes it before the image build. Enforced: both seed scripts, the `mysqldump` export and the `rm -f "${TMP_SANITIZED_DB_FILE}"` that follows it.
  - I10 Dump contents reach the server only through `mysql` on standard input, and a shell never evaluates them. Enforced: `import_db` in both seed scripts.
  - I15 The seed script removes `LOG_DIR` and creates it again with mode 700, so only the owner can open the logs, which can quote dump values. The log files inside take the caller's umask, so the mode of the directory is the only control. Enforced: `(umask 077 && mkdir -p "${LOG_DIR}")` in both seed scripts.
- sinks: `docker exec ... mysql`, `docker stop -t 600` of the captured container, then `docker cp` of its data directory to `TMP_STRUCTURE_DIR`, `chmod -R g+rwX` on `TMP_STRUCTURE_DIR`, `docker buildx build --push` and `docker pull` of the destination image. Stage 3 tests the copy it pulls from P5's registry. The image gets group 0 from `COPY --chown=mysql:0`, with no `RUN` after the copy. The log files in `LOG_DIR` hold the container logs and the output of `docker pull`, `mysql_upgrade`, the `mysql` client and `mysqldump`, so a client error can quote a dump value. The script creates `LOG_DIR` with mode 700, keeps the logs after seeding and prints them when seeding fails. Each task checks the status of its commands and stops seeding with a `[FAIL]` line; the scripts don't set `pipefail`, so `run_logged` returns the status of the command it runs.

### S3 Images
- paths: `mariadb/10.11.Dockerfile`, `mariadb/entrypoint.bash`, `mysql/8.4.Dockerfile`, `mysql/disable-binlog.cnf`
- reached by: P2, P4, P5
- input: the base image, environment variables the operator sets and files in `/docker-entrypoint-initdb.d`.
- invariants:
  - I11 The MariaDB entrypoint keeps the root and user passwords, and the SQL that sets them, out of container output. Enforced: `mariadb/entrypoint.bash` init branch.
  - I12 MySQL binary logging is off, so the captured data holds no binary log of the import. Enforced: `mysql/disable-binlog.cnf`.
- sinks: container output and the `.my.cnf` the entrypoint writes into the data directory.

### S4 Agent configuration
- paths: `.claude/settings.json`
- reached by: P1, and P3 through text that an agent session reads (assumed)
- input: the commands an agent proposes.
- invariants:
  - I13 The shared allow list approves only the documented test and build commands. It approves no `docker run` and no `docker build` beyond the documented builds. Enforced: `.claude/settings.json` `permissions.allow`.
- sinks: commands that run on a maintainer's machine without a prompt.

## Global invariants
- G1 Both seed scripts read the same variables, because they share 1 public surface. Enforced: `tests/bats/seed-surface.bats`.
