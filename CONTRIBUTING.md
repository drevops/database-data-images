# Contributing

Thank you for considering a contribution to this project. This guide covers setting up a local environment and running the linting and tests that CI runs on your pull request. To release a version, follow [`RELEASING.md`](RELEASING.md).

## Local setup

You'll need Docker, Node.js, `shfmt` and `shellcheck`. Install the BATS test dependencies:

```shell
npm --prefix tests/bats ci --ignore-scripts
```

## Linting

```shell
shfmt -i 2 -ci -s -d mariadb/seed.mariadb.sh mysql/seed.mysql.sh tests/bats/*.bash tests/bats/*.bats
shellcheck mariadb/seed.mariadb.sh mysql/seed.mysql.sh tests/bats/*.bash tests/bats/*.bats
```

## Testing

Tests run for the host platform by default.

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
- Add tests with every feature and every bug fix. A test for a bug fix fails without the fix.
- Make every check on the pull request pass. The `main` branch ruleset blocks the merge until they do.

The checks come from these workflows:

- `Test`, which lints the seed scripts and runs the Goss and BATS tests for each engine
- `Audit`, which scans the workflows with CodeQL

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
