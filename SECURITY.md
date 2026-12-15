# Security policy

This page is for anyone who finds a security issue in this project or wants to check that a release came from it.

## Supported versions

Critical security fixes go into the latest release and the release before it. Fixes ship in the monthly releases, which follow CalVer. Before you report an issue, confirm that it affects 1 of those 2 releases or `main`.

## Report a vulnerability

Report a vulnerability privately, so it stays hidden until a fix is out. Use either channel:

- Open a [private security advisory](https://github.com/drevops/database-data-images/security/advisories/new). The same form opens from **Report a vulnerability** on the repository's **Security** tab.
- Email security@drevops.com.

Keep the details out of public issues, pull requests and discussions.

Include the following in your report:

- The affected version, or the commit on `main`
- What an attacker can do with the issue
- The steps to reproduce it, with a proof of concept when you have one
- Any fix or workaround you know of

## What happens after you report

We reply to every report within 14 days. When we confirm the issue, we agree a disclosure date with you and prepare the fix in a private fork.

We disclose the issue in a GitHub security advisory, published with the release that fixes it. The advisory credits you unless you ask to stay anonymous, and it carries a CVE identifier when the issue needs one.

## Verify a seed script

Each release carries a SHA-256 checksum file and a build provenance attestation for the seed scripts. The attestation shows that this repository's release workflow built the script. To verify a downloaded seed script:

1. From the release page, download the script and `database-data-images-TAG.sha256`.
2. Check the checksum:

   ```bash
   sha256sum --check --ignore-missing database-data-images-TAG.sha256
   ```

   On macOS, run `shasum -a 256 --check --ignore-missing database-data-images-TAG.sha256` instead.

3. Check the attestation with [GitHub CLI](https://cli.github.com/). The check passes only for a file that `release-docker.yml` built from the release's tag:

   ```bash
   gh attestation verify ASSET --repo drevops/database-data-images --cert-identity-regex '^https://github\.com/(?i:drevops/database-data-images)/\.github/workflows/release-docker\.yml@refs/tags/\QTAG\E$'
   ```

Replace `TAG` with the release's tag and `ASSET` with the downloaded filename, such as `seed.mysql.sh`. The attestation names the repository with its exact case, so `(?i:...)` matches the repository in any case. `\Q...\E` matches the tag literally.

## Verify a Docker image

Each release image carries a build provenance attestation. Check it with [GitHub CLI](https://cli.github.com/). The check passes only for an image that `release-docker.yml` built from the release's tag:

```bash
gh attestation verify oci://drevops/db-data-mysql-8.4:TAG --repo drevops/database-data-images --cert-identity-regex '^https://github\.com/(?i:drevops/database-data-images)/\.github/workflows/release-docker\.yml@refs/tags/\QTAG\E$'
```

To verify the image on GitHub Container Registry, add the registry to the name:

```bash
gh attestation verify oci://ghcr.io/drevops/db-data-mysql-8.4:TAG --repo drevops/database-data-images --cert-identity-regex '^https://github\.com/(?i:drevops/database-data-images)/\.github/workflows/release-docker\.yml@refs/tags/\QTAG\E$'
```

Replace `TAG` with the release's version tag, such as `26.12.0`, which is also the image tag. Verify a version-tagged image: `canary` images carry no attestation, and `latest` has no release tag to check against. The same commands check `drevops/db-data-mariadb-10.11`, `ghcr.io/drevops/db-data-mariadb-10.11` and `drevops/mariadb-drupal-data`. A name without a registry resolves to Docker Hub.
