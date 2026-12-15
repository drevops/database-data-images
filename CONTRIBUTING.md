# Contributing

Thank you for considering a contribution to this project. This guide covers setting up a local environment and running the linting and tests that CI runs on your pull request. To release a version, follow [`RELEASING.md`](RELEASING.md).

## Local setup

You'll need Docker, Node.js, `shfmt`, `shellcheck` and [Goss](https://github.com/goss-org/goss) with its `dgoss` wrapper. Install the BATS test dependencies:

```shell
npm --prefix tests/bats ci --ignore-scripts
```

## Linting

```shell
shfmt -i 2 -ci -s -d mariadb/seed.mariadb.sh mysql/seed.mysql.sh tests/bats/*.bash tests/bats/*.bats
shellcheck mariadb/seed.mariadb.sh mysql/seed.mysql.sh tests/bats/*.bash tests/bats/*.bats
```

## Building

Build each image for the host platform from its Dockerfile:

```shell
docker build -t drevops/db-data-mariadb-10.11:local -f mariadb/10.11.Dockerfile mariadb
docker build -t drevops/db-data-mysql-8.4:local -f mysql/8.4.Dockerfile mysql
```

## Testing

The Goss tests check the structure of each image, such as its files, users and running processes. `dgoss` runs the `goss` binary inside the container, so on macOS set `GOSS_PATH` to a Linux build of `goss` for the image's architecture. Build the image under a test tag, then run the tests for its engine:

```shell
docker build -t gosstestorg/gosstestimage:goss-test-tag -f mariadb/10.11.Dockerfile mariadb
GOSS_FILES_PATH=tests/dgoss/mariadb dgoss run -i gosstestorg/gosstestimage:goss-test-tag

docker build -t gosstestorg/gosstestimage:goss-test-tag -f mysql/8.4.Dockerfile mysql
GOSS_FILES_PATH=tests/dgoss/mysql dgoss run -i gosstestorg/gosstestimage:goss-test-tag
```

The BATS tests build the images, seed them and check the result. They run for the host platform by default.

```shell
# All tests.
tests/bats/node_modules/.bin/bats tests/bats --tap

# Individual test files.
tests/bats/node_modules/.bin/bats tests/bats/image.mariadb.bats --tap
tests/bats/node_modules/.bin/bats tests/bats/image.mysql.bats --tap
tests/bats/node_modules/.bin/bats tests/bats/seed.mariadb.bats --tap
tests/bats/node_modules/.bin/bats tests/bats/seed.mysql.bats --tap
tests/bats/node_modules/.bin/bats tests/bats/seed-surface.bats --tap
tests/bats/node_modules/.bin/bats tests/bats/helper.bats --tap
```

The tests copy the repository at its last commit, so commit your changes before running them. The seeding tests push images to `drevops/db-data-test` on Docker Hub, so run `docker login` with an account that can push there. To push to another repository, set `TEST_DOCKER_REPOSITORY`.

The 2 seed scripts are standalone copies, because consumers download a single file. Each script has its own test file, named after its engine. Apply a change to both scripts and both test files, unless it's specific to 1 engine. Both scripts must read the same variables, and `tests/bats/seed-surface.bats` fails when they differ.

## Submit a change

Follow these rules for every pull request:

- Open the pull request against `main`.
- Format and check the shell code with the `shfmt` and `shellcheck` commands in [Linting](#linting).
- Add tests with every feature and every bug fix. A test for a bug fix fails without the fix.
- Make every check on the pull request pass. The `main` branch ruleset blocks the merge until they do.

The `main` branch ruleset requires these checks:

| Check | Reported by | What it checks |
|---|---|---|
| `Lint` | `Lint` workflow | Checks the shell code with `shfmt` and `shellcheck` |
| The 4 `Test` jobs, such as `Test MySQL, Arch arm64` | `Test` workflow | Runs the Goss and BATS tests for each engine and architecture |
| `Security` | `Audit` workflow | Scans the workflows with CodeQL |
| `CodeQL` | Code scanning | Reports the CodeQL results for the pull request |
| `Audit` | `Audit` workflow | Runs OpenSSF Scorecard on `main`; skipped on pull requests |
| `codecov/project` and `codecov/patch` | Codecov | Checks the coverage of the whole project and of the changed lines |

To report a security issue, follow [`SECURITY.md`](SECURITY.md) instead of opening a pull request.

## Maintain the project

Only the project's maintainers need the steps in this section.

### Update dependencies

Renovate opens a pull request for each dependency update and merges it after CI passes. It waits 7 days after a version is published before it offers the version. The merged updates ship in the `canary` images.

### Update from the template

To pull the latest infrastructure from the Scaffold template into this project, ask Claude Code to "update scaffold". Claude Code follows the instructions in [`AGENTS.md`](AGENTS.md).

### Configure the GitHub repository

To apply the Scaffold repository settings, labels, security settings and rulesets to this project's GitHub repository, run the following command in the project's root directory:

```bash
curl -fsSL https://getscaffold.dev/install.sh | bash -s -- github
```

The command needs [GitHub CLI](https://cli.github.com) and a GitHub token in `SCAFFOLD_GITHUB_TOKEN`. The [GitHub repository setup](https://getscaffold.dev/github) page lists the permissions the token needs. Add `--dry-run` to print the changes without making them. The command deletes every label that Scaffold doesn't list, so add `--no-github-labels-prune` to keep labels of your own.

After the repository is configured, follow [Harden your project](https://getscaffold.dev/harden) for the security steps that only the project's owner can take, such as earning the OpenSSF Best Practices badge.
