# Releasing

Follow this guide to release a new version of this project. It's for maintainers with write access to the repository. It covers what a release publishes, the secrets and variables the release workflows need and the steps to publish a version. To change the code, follow [`CONTRIBUTING.md`](CONTRIBUTING.md).

## Versioning

This project uses _Year-Month-Patch_ versioning:

- `YY`: The last 2 digits of the year, such as `23` for 2023.
- `m`: The month as a number, such as `4` for April.
- `patch`: The patch number within the month, starting at `0`.

Example: `23.4.2` indicates the third patch in April 2023.

Versions follow the versions of the upstream [MariaDB](https://hub.docker.com/r/uselagoon/mariadb-10.11-drupal/tags) and [MySQL](https://hub.docker.com/r/uselagoon/mysql-8.4/tags) images to ease maintenance. We release at least once a month.

## What a release publishes

A version tag is 3 numbers with an optional suffix, such as `26.12.0` or `26.12.0-rc.1`, with no `v`. Pushing a version tag starts the `Release Docker` workflow. The workflow checks the tag before it builds anything. It stops when the tag doesn't match the version format or the tagged commit isn't on `main`.

`Release Docker` publishes the following:

| What | Where | Tags or names |
|---|---|---|
| MariaDB image | `drevops/db-data-mariadb-10.11` on Docker Hub and `ghcr.io/drevops/db-data-mariadb-10.11` on GitHub Container Registry (GHCR) | The version and `latest` |
| Copy of the MariaDB image, until 1 March 2027 | `drevops/mariadb-drupal-data` on Docker Hub | The version and `latest` |
| MySQL image | `drevops/db-data-mysql-8.4` on Docker Hub and `ghcr.io/drevops/db-data-mysql-8.4` on GHCR | The version and `latest` |
| Seed scripts | Release assets | `seed.mariadb.sh`, `seed.mysql.sh` and `seed.sh`, a copy of `seed.mariadb.sh` kept until 1 March 2027 |
| Checksums | Release asset | `database-data-images-TAG.sha256` |
| Build attestation of the seed scripts | Release asset | `database-data-images-TAG.intoto.jsonl` |

In asset names, `TAG` is the version tag. A tag with a suffix, such as `26.12.0-rc.1`, tags the images with the version only. It publishes a pre-release with its own generated notes and leaves the draft for the final release.

`Release Docker` pushes 1 build of each image to every name in its row, so every copy has the same digest. Each copy gets a build provenance attestation and a software bill of materials (SBOM), stored in its registry next to the image. The `.intoto.jsonl` file holds the attestation of the seed scripts: a signed record of the workflow run that produced them. [`SECURITY.md`](SECURITY.md) shows how to verify an asset and an image.

The other workflows publish between releases:

- `Draft release notes` updates a draft release on every push to `main`, with notes for every pull request merged since the last release.
- `Test` pushes both images, tagged `canary`, to every name in the table on every push to `main`.

## Set up the release workflows

`Release Docker` signs in to Docker Hub with 2 repository secrets, and `Draft release notes` names its draft from a repository variable. To add them:

1. In the repository, open **Settings > Secrets and variables > Actions**.
2. On the **Secrets** tab, add a `DOCKER_USER` secret with your Docker Hub username.
3. Add a `DOCKER_PASS` secret with a Docker Hub access token.
4. On the **Variables** tab, add a `RELEASE_VERSION_SCHEME` variable with the value `calver`.

`Release Docker` and the canary job sign in to GHCR with the workflow's `GITHUB_TOKEN`, so GHCR needs no secret. The GHCR names start with the repository owner. A new organization package can start out private, and anonymous pulls of a private package fail. After the first push to GHCR, make each package public:

1. Open the `db-data-mariadb-10.11` package on the organization's [**Packages**](https://github.com/orgs/drevops/packages) page.
2. Click **Package settings**.
3. Under **Danger Zone**, click **Change visibility**, select **Public** and confirm.
4. Confirm that the package page lists `drevops/database-data-images` as its repository.
5. Repeat steps 1-4 for the `db-data-mysql-8.4` package.

## Release a version

A release starts with a version tag on a commit in `main`. `Release Docker` attaches every asset to the draft release and then publishes it. Never click **Publish release** on the draft: with release immutability on, a published release takes no new assets.

To release a version:

1. Update your local `main` branch:

   ```bash
   git switch main
   git pull
   ```

2. On the **Releases** page, note the draft release's tag, such as `26.12.0`. Tag the latest commit with it and push the tag:

   ```bash
   git tag 26.12.0
   git push origin 26.12.0
   ```

3. On the **Actions** tab, open the `Release Docker` run for the tag. Confirm that every job passes.
4. On the **Releases** page, confirm that the release for the tag is published and carries every asset in [What a release publishes](#what-a-release-publishes).
5. Optional: Edit the release title or notes. The workflow titles the release with the tag.
6. Download `seed.mysql.sh` from the release and verify its attestation:

   ```bash
   gh attestation verify seed.mysql.sh --repo drevops/database-data-images
   ```

7. Verify the pushed images with the commands in [`SECURITY.md`](SECURITY.md). Then confirm that the GHCR images pull on both architectures without signing in. Replace `26.12.0` with the version you pushed:

   ```bash
   docker logout ghcr.io
   docker pull --platform linux/amd64 ghcr.io/drevops/db-data-mysql-8.4:26.12.0
   docker pull --platform linux/arm64 ghcr.io/drevops/db-data-mysql-8.4:26.12.0
   docker pull --platform linux/amd64 ghcr.io/drevops/db-data-mariadb-10.11:26.12.0
   docker pull --platform linux/arm64 ghcr.io/drevops/db-data-mariadb-10.11:26.12.0
   ```

When a job fails on a transient error, such as a Docker Hub timeout, re-run the failed jobs from the run's page. When the cause needs a code change, fix it on `main` and release the next patch version.

## Change the release process

The maintainers decide how this project releases. To change where a release starts or where its assets get built, change `.github/workflows/release-docker.yml`.

When the process changes, update this guide in the same pull request as the workflow change. Keep these parts of the guide current:

- Where a release starts, and the commands or buttons that start it
- What each workflow publishes, and where
- The secrets and settings each workflow needs
- The checks that confirm a release worked

The [Scaffold release documentation](https://getscaffold.dev/ci/release) explains each release workflow in depth.
