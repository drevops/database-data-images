#!/usr/bin/env bats
#
# tests/bats/node_modules/.bin/bats --tap tests/bats/seed.mariadb.bats
#
# These tests run for the host platform by default. To run them for another
# platform, set DOCKER_DEFAULT_PLATFORM to that platform; the Docker buildx
# driver must support it.
#
# DOCKER_DEFAULT_PLATFORM=linux/arm64 tests/bats/node_modules/.bin/bats --tap tests/bats/seed.mariadb.bats
#
# The tests copy the source code at the last commit into the test directory,
# so uncommitted changes are not tested.
#
# shellcheck disable=SC2030,SC2031

load _helper

@test "Seeding of the data works" {
  tag="${TEST_DOCKER_TAG}"
  export BASE_IMAGE="${TEST_DOCKER_REPOSITORY}:${tag}-base"
  destination_image="${TEST_DOCKER_REPOSITORY}:${tag}-destination"

  step "Prepare base image."

  substep "Copy fixture database dump."
  file="${BUILD_DIR}/db.sql"
  cp "${BATS_TEST_DIRNAME}/fixtures/db.sql" "${file}"

  substep "Build and push a fresh base image tagged with ${BASE_IMAGE}."
  docker buildx build --platform "${BUILDX_PLATFORMS}" --load --push --no-cache -t "${BASE_IMAGE}" -f mariadb/10.11.Dockerfile mariadb

  step "Assert seeding stops before building the image when the dump creates no tables."

  echo "SET NAMES utf8mb4;" >"${BUILD_DIR}/no-tables.sql"
  run ./mariadb/seed.mariadb.sh "${BUILD_DIR}/no-tables.sql" "${destination_image}"
  assert_failure
  assert_output_contains "[FAIL] The ${BUILD_DIR}/no-tables.sql file created no tables in container"
  assert_output_not_contains "Imported the database from the ${BUILD_DIR}/no-tables.sql file."
  assert_output_not_contains "Stage 2:"

  substep "Assert that the container holding the imported database was removed."
  run docker ps --all --quiet --filter "ancestor=${BASE_IMAGE}"
  assert_success
  assert_output ""

  step "Assert seeding without mysql upgrade works."

  # The test's `BUILDX_PLATFORMS` is named differently from the seeding
  # script's `DESTINATION_PLATFORMS` to keep test-environment image builds
  # separate from the seeding process.
  export DESTINATION_PLATFORMS="${BUILDX_PLATFORMS}"

  # The base image has no imported database, so Stage 3 fails if it tests this
  # local image instead of the pushed one.
  substep "Tag the base image locally as ${destination_image}."
  docker tag "${BASE_IMAGE}" "${destination_image}"

  substep "Run database seeding script for ${destination_image} from the base image ${BASE_IMAGE} for destination platform(s) ${DESTINATION_PLATFORMS}."
  ./mariadb/seed.mariadb.sh "${file}" "${destination_image}" >&3

  substep "Start container from the seeded image ${destination_image}."
  # The container runs as a non-root user to imitate limited host permissions.
  cid="$(docker run --user 1000 -d "${destination_image}" 2>&3)"

  wait_mysql "${cid}"

  substep "Assert that the server started from the captured data files without crash recovery."
  run docker logs "${cid}"
  assert_success
  assert_output_not_contains "crash recovery"

  substep "Assert that data was captured into the new image."
  run docker exec --user 1000 "${cid}" /usr/bin/mysql -e "USE drupal; SHOW TABLES;" drupal
  assert_success
  assert_output_contains "users"

  # The fixture is smaller than DB_LAYER_SIZE, so 'auto' uses 1 layer.
  assert_database_layers "${destination_image}" 1

  substep "Assert that the data was captured as imported without sanitization."
  run docker exec --user 1000 "${cid}" /usr/bin/mysql -e "SELECT mail FROM users_field_data WHERE uid = 1;" drupal
  assert_success
  assert_output_contains "admin@example.com"

  # Control for the sanitization test, where the same search must find nothing.
  run docker run --rm --entrypoint grep "${destination_image}" -rl "admin@example.com" /home/db-data
  assert_success

  assert_upgrade_on_request "${cid}" "${destination_image}"
}

# Asserts that the running container skipped the upgrade, and that another
# container from the same seeded image performs it on request.
assert_upgrade_on_request() {
  substep "Assert that the mysql upgrade was skipped by default."
  run docker logs "${1}"
  assert_success
  assert_output_not_contains "starting mysql upgrade"

  step "Assert mysql upgrade works in container started from already seeded image."

  substep "Start container from the seeded image ${2} and request an upgrade."
  # The container runs as a non-root user to imitate limited host permissions.
  local upgraded_cid
  upgraded_cid="$(docker run --user 1000 -d -e MARIADB_FORCE_UPGRADE=1 "${2}" 2>&3)"

  wait_mysql "${upgraded_cid}"

  substep "Assert that the mysql upgrade was performed."
  run docker logs "${upgraded_cid}"
  assert_success
  assert_output_contains "starting mysql upgrade"

  substep "Assert that data is present in the new image after the upgrade."
  run docker exec --user 1000 "${upgraded_cid}" /usr/bin/mysql -e "USE drupal; SHOW TABLES;" drupal
  assert_success
  assert_output_contains "users"
}

@test "Seeding of the data works with .dockerignore" {
  tag="${TEST_DOCKER_TAG}"
  export BASE_IMAGE="${TEST_DOCKER_REPOSITORY}:${tag}-base"
  destination_image="${TEST_DOCKER_REPOSITORY}:${tag}-destination"

  step "Prepare .dockerignore file."
  echo ".db-structure" >.dockerignore
  assert_file_not_exists .dockerignore.bak

  step "Prepare base image."

  substep "Copy fixture database dump."
  file="${BUILD_DIR}/db.sql"
  cp "${BATS_TEST_DIRNAME}/fixtures/db.sql" "${file}"

  substep "Build and push a fresh base image tagged with ${BASE_IMAGE}."
  docker buildx build --platform "${BUILDX_PLATFORMS}" --load --push --no-cache -t "${BASE_IMAGE}" -f mariadb/10.11.Dockerfile mariadb

  step "Assert seeding without mysql upgrade works."

  # The test's `BUILDX_PLATFORMS` is named differently from the seeding
  # script's `DESTINATION_PLATFORMS` to keep test-environment image builds
  # separate from the seeding process.
  export DESTINATION_PLATFORMS="${BUILDX_PLATFORMS}"
  substep "Run database seeding script for ${destination_image} from the base image ${BASE_IMAGE} for destination platform(s) ${DESTINATION_PLATFORMS} in 3 layers."
  DB_LAYERS=3 ./mariadb/seed.mariadb.sh "${file}" "${destination_image}" >&3
  assert_file_not_exists .dockerignore.bak

  substep "Start container from the seeded image ${destination_image}."
  # The container runs as a non-root user to imitate limited host permissions.
  cid="$(docker run --user 1000 -d "${destination_image}" 2>&3)"

  wait_mysql "${cid}"

  substep "Assert that data was captured into the new image."
  run docker exec --user 1000 "${cid}" /usr/bin/mysql -e "USE drupal; SHOW TABLES;" drupal
  assert_success
  assert_output_contains "users"

  substep "Assert that the data spread across layers is readable."
  run docker exec --user 1000 "${cid}" /usr/bin/mysql -e "SELECT mail FROM users_field_data WHERE uid = 1;" drupal
  assert_success
  assert_output_contains "admin@example.com"

  assert_database_layers "${destination_image}" 3

  assert_upgrade_on_request "${cid}" "${destination_image}"
}

@test "Seeding sanitizes the data when SANITIZE_PROCEED is 1" {
  tag="${TEST_DOCKER_TAG}"
  export BASE_IMAGE="${TEST_DOCKER_REPOSITORY}:${tag}-base"
  destination_image="${TEST_DOCKER_REPOSITORY}:${tag}-destination"

  step "Prepare base image."

  substep "Copy fixture database dump and sanitization file to the default SANITIZE_FILE location."
  file="${BUILD_DIR}/db.sql"
  cp "${BATS_TEST_DIRNAME}/fixtures/db.sql" "${file}"
  mkdir -p scripts
  cp "${BATS_TEST_DIRNAME}/fixtures/sanitize.sql" scripts/sanitize.sql

  substep "Build and push a fresh base image tagged with ${BASE_IMAGE}."
  docker buildx build --platform "${BUILDX_PLATFORMS}" --load --push --no-cache -t "${BASE_IMAGE}" -f mariadb/10.11.Dockerfile mariadb

  export DESTINATION_PLATFORMS="${BUILDX_PLATFORMS}"
  export SANITIZE_PROCEED=1

  step "Assert seeding stops before building the image when a sanitization query fails."

  echo "UPDATE missing_table SET mail = NULL;" >"${BUILD_DIR}/broken.sql"
  run env SANITIZE_FILE="${BUILD_DIR}/broken.sql" ./mariadb/seed.mariadb.sh "${file}" "${destination_image}"
  assert_failure
  assert_output_contains "[FAIL] Unable to sanitize the database with the queries from the ${BUILD_DIR}/broken.sql file."
  assert_output_not_contains "Stage 2:"

  substep "Assert that the container holding the unsanitized database was removed."
  run docker ps --all --quiet --filter "ancestor=${BASE_IMAGE}"
  assert_success
  assert_output ""

  step "Assert seeding stops before building the image when the dump creates a database account."

  cp "${file}" "${BUILD_DIR}/db-accounts.sql"
  echo "CREATE USER 'extra'@'%' IDENTIFIED BY 'extra';" >>"${BUILD_DIR}/db-accounts.sql"
  run ./mariadb/seed.mariadb.sh "${BUILD_DIR}/db-accounts.sql" "${destination_image}"
  assert_failure
  assert_output_contains "The database dump or the sanitization queries change accounts, grants or other tables in the 'mysql' system database, which the sanitized export does not carry into the image; remove those statements."
  assert_output_not_contains "Stage 2:"

  step "Assert seeding stops before building the image when the dump changes the time zone tables."

  cp "${file}" "${BUILD_DIR}/db-time-zones.sql"
  echo "INSERT INTO mysql.time_zone (Use_leap_seconds) VALUES ('N');" >>"${BUILD_DIR}/db-time-zones.sql"
  run ./mariadb/seed.mariadb.sh "${BUILD_DIR}/db-time-zones.sql" "${destination_image}"
  assert_failure
  assert_output_contains "The database dump or the sanitization queries change accounts, grants or other tables in the 'mysql' system database, which the sanitized export does not carry into the image; remove those statements."
  assert_output_not_contains "Stage 2:"

  step "Assert seeding stops before building the image when the sanitization queries grant a database privilege."

  echo "GRANT SELECT ON drupal.* TO 'root'@'localhost';" >"${BUILD_DIR}/grant.sql"
  run env SANITIZE_FILE="${BUILD_DIR}/grant.sql" ./mariadb/seed.mariadb.sh "${file}" "${destination_image}"
  assert_failure
  assert_output_contains "Sanitized the database with the queries from the ${BUILD_DIR}/grant.sql file."
  assert_output_contains "The database dump or the sanitization queries change accounts, grants or other tables in the 'mysql' system database, which the sanitized export does not carry into the image; remove those statements."
  assert_output_not_contains "Stage 2:"

  step "Assert seeding with sanitization works."

  run ./mariadb/seed.mariadb.sh "${file}" "${destination_image}"
  assert_success
  assert_output_contains "Sanitization: enabled; the queries from ./scripts/sanitize.sql run before the database is captured."
  assert_output_contains "Sanitized the database with the queries from the ./scripts/sanitize.sql file."
  assert_file_not_exists .db-sanitized.sql

  substep "Start container from the seeded image ${destination_image}."
  # The container runs as a non-root user to imitate limited host permissions.
  cid="$(docker run --user 1000 -d "${destination_image}" 2>&3)"

  wait_mysql "${cid}"

  substep "Assert that the personal data was replaced and the 4-byte character survived the export."
  run docker exec --user 1000 "${cid}" /usr/bin/mysql --default-character-set=utf8mb4 -e "SELECT name, mail, init FROM users_field_data WHERE uid = 1;" drupal
  assert_success
  assert_output_contains "user 1 🧹"
  assert_output_contains "user+1@localhost"
  assert_output_not_contains "admin@example.com"

  substep "Assert that the truncated table is empty."
  run docker exec --user 1000 "${cid}" /usr/bin/mysql --skip-column-names -e "SELECT COUNT(*) FROM watchdog;" drupal
  assert_success
  assert_output "0"

  substep "Assert that the export carried over the other database, whose name has a space."
  run docker exec --user 1000 "${cid}" /usr/bin/mysql --skip-column-names -e 'SELECT id FROM `drupal extra`.extra;' drupal
  assert_success
  assert_output "1"

  substep "Assert that no data file in the image holds the original value."
  # The default seeding test finds this value with the same search.
  run docker run --rm --entrypoint grep "${destination_image}" -rl "admin@example.com" /home/db-data
  assert_output ""
  assert_equal "1" "${status}"
}

@test "Seeding restores .dockerignore when it fails before a container starts" {
  # Every Docker call fails, so seeding stops at the base image pull.
  mock_docker="$(mock_command "docker")"
  mock_set_status "${mock_docker}" 1

  cp "${BATS_TEST_DIRNAME}/fixtures/db.sql" "${BUILD_DIR}/db.sql"
  echo ".db-structure" >.dockerignore

  run ./mariadb/seed.mariadb.sh "${BUILD_DIR}/db.sql" "myorg/myimage"
  assert_failure
  assert_output_contains "No logs available to display."
  assert_output_contains "Restored .dockerignore from .dockerignore.bak."
  assert_file_exists .dockerignore
  assert_file_not_exists .dockerignore.bak
}

@test "Destination image is resolved from the environment and the argument" {
  # Every Docker call fails, so seeding stops after printing its settings.
  mock_docker="$(mock_command "docker")"
  mock_set_status "${mock_docker}" 1

  cp "${BATS_TEST_DIRNAME}/fixtures/db.sql" "${BUILD_DIR}/db.sql"

  # Columns: DESTINATION_IMAGE, DST_IMAGE, the second argument and the
  # expected output. An empty value leaves that source unset.
  # shellcheck disable=SC2034
  TEST_CASES=(
    "" "" "myorg/argument" "Destination image: myorg/argument:latest"
    "myorg/destination:1.0" "" "" "Destination image: myorg/destination:1.0"
    "" "myorg/alias" "" "Destination image: myorg/alias:latest"
    "" "myorg/alias" "" "DST_IMAGE is deprecated; use DESTINATION_IMAGE instead."
    "myorg/destination" "myorg/alias" "myorg/argument" "Destination image: myorg/destination:latest"
    "" "myorg/alias" "myorg/argument" "Destination image: myorg/alias:latest"
    "" "" "" "Destination Docker image name must be provided as the second argument."
    "destination" "" "" "destination should be in the format myorg/myimage."
  )
  dataprovider_run "seed_with_destination" 4

  substep "Assert that the deprecation notice is not printed without DST_IMAGE."
  run seed_with_destination "myorg/destination" "" ""
  assert_failure
  assert_output_not_contains "DST_IMAGE is deprecated"
}

seed_with_destination() {
  local args=("${BUILD_DIR}/db.sql")

  if [ -n "${3}" ]; then
    args+=("${3}")
  fi

  DESTINATION_IMAGE="${1}" DST_IMAGE="${2}" ./mariadb/seed.mariadb.sh "${args[@]}"
}

@test "Destination image is tagged and reported for its registry" {
  mock_docker="$(mock_command "docker")"
  mock_docker_seeding "${mock_docker}"

  cp "${BATS_TEST_DIRNAME}/fixtures/db.sql" "${BUILD_DIR}/db.sql"

  # Columns: the destination image and the expected destination image and
  # last line of the output.
  # shellcheck disable=SC2034
  TEST_CASES=(
    "myorg/myimage" "destination=myorg/myimage:latest last=https://hub.docker.com/r/myorg/myimage/tags"
    "myorg/myimage:1.0" "destination=myorg/myimage:1.0 last=https://hub.docker.com/r/myorg/myimage/tags"
    "docker.io/myorg/myimage" "destination=docker.io/myorg/myimage:latest last=https://hub.docker.com/r/myorg/myimage/tags"
    "docker.io/myorg/myimage:1.0" "destination=docker.io/myorg/myimage:1.0 last=https://hub.docker.com/r/myorg/myimage/tags"
    "index.docker.io/myorg/myimage:1.0" "destination=index.docker.io/myorg/myimage:1.0 last=https://hub.docker.com/r/myorg/myimage/tags"
    "ghcr.io/myorg/myimage" "destination=ghcr.io/myorg/myimage:latest last=ghcr.io/myorg/myimage:latest"
    "ghcr.io/myorg/myimage:1.0" "destination=ghcr.io/myorg/myimage:1.0 last=ghcr.io/myorg/myimage:1.0"
    "localhost:5055/myorg/myimage" "destination=localhost:5055/myorg/myimage:latest last=localhost:5055/myorg/myimage:latest"
    "localhost:5055/myorg/myimage:canary" "destination=localhost:5055/myorg/myimage:canary last=localhost:5055/myorg/myimage:canary"
    "localhost:5055/myimage" "destination=localhost:5055/myimage:latest last=localhost:5055/myimage:latest"
    "localhost/myorg/myimage" "destination=localhost/myorg/myimage:latest last=localhost/myorg/myimage:latest"
    "10.0.0.1:5000/myorg/myimage" "destination=10.0.0.1:5000/myorg/myimage:latest last=10.0.0.1:5000/myorg/myimage:latest"
    "MyRegistry/myorg/myimage:1.0" "destination=MyRegistry/myorg/myimage:1.0 last=MyRegistry/myorg/myimage:1.0"
  )
  dataprovider_run "seed_to_destination" 2
}

# Runs seeding to the destination image in the argument, then prints the
# destination image it reports and the last line of its output.
seed_to_destination() {
  local seed_output
  seed_output="$(./mariadb/seed.mariadb.sh "${BUILD_DIR}/db.sql" "${1}" 2>&1)"

  local destination
  destination="$(echo "${seed_output}" | sed -n 's/^ *Destination image: //p')"

  local last_line
  last_line="$(echo "${seed_output}" | sed -n '$s/^ *//p')"

  echo "destination=${destination} last=${last_line}"
}

@test "Stage 3 pulls the pushed image before testing it" {
  mock_docker="$(mock_command "docker")"
  mock_docker_seeding "${mock_docker}"

  cp "${BATS_TEST_DIRNAME}/fixtures/db.sql" "${BUILD_DIR}/db.sql"

  # Columns: the image whose pull fails and the expected outcome and Docker
  # calls after the image build.
  # shellcheck disable=SC2034
  TEST_CASES=(
    "" "status=success calls=pull myorg/myimage:latest;run --user=1000 -d myorg/myimage:latest"
    "myorg/myimage:latest" "status=failure calls=pull myorg/myimage:latest"
  )
  dataprovider_run "seed_mariadb_stage3_calls" 2 assert_output
}

seed_mariadb_stage3_calls() {
  seed_stage3_calls ./mariadb/seed.mariadb.sh "${mock_docker}" "${1}"
}

@test "The database server stops before its data files are copied" {
  mock_docker="$(mock_command "docker")"
  mock_docker_seeding "${mock_docker}"

  cp "${BATS_TEST_DIRNAME}/fixtures/db.sql" "${BUILD_DIR}/db.sql"

  run seed_copy_calls ./mariadb/seed.mariadb.sh "${mock_docker}"
  assert_success
  assert_output "before-copy=stop -t 600 fake-container locks=0"
}

@test "Every task ends with a pass or a failure" {
  mock_docker="$(mock_command "docker")"
  mock_docker_seeding "${mock_docker}"

  cp "${BATS_TEST_DIRNAME}/fixtures/db.sql" "${BUILD_DIR}/db.sql"
  cp "${BATS_TEST_DIRNAME}/fixtures/sanitize.sql" "${BUILD_DIR}/sanitize.sql"
  echo ".db-structure" >.dockerignore

  # Columns: the start of the failing Docker call, SANITIZE_PROCEED and the
  # expected output.
  # shellcheck disable=SC2034
  TEST_CASES=(
    "" "0" "tasks=closed last-fail=none"
    "" "1" "tasks=closed last-fail=none"
    "pull myorg/base" "0" "tasks=closed last-fail=[FAIL] Unable to pull the base image myorg/base:latest."
    "run -d myorg/base" "0" "tasks=closed last-fail=[FAIL] Unable to start a container from the image myorg/base:latest."
    "exec -i fake-container sh" "0" "tasks=closed last-fail=[FAIL] The database server did not start in container fake-contain."
    "exec -i fake-container /usr/bin/mysql" "0" "tasks=closed last-fail=[FAIL] Unable to import the database from the ${BUILD_DIR}/db.sql file."
    "exec fake-container /usr/bin/mysql --skip-column-names --batch -e CHECKSUM" "1" "tasks=closed last-fail=[FAIL] Unable to read the checksums of the tables in the 'mysql' system database."
    "exec -i fake-container /usr/bin/mysql --default-character-set" "1" "tasks=closed last-fail=[FAIL] Unable to sanitize the database with the queries from the ${BUILD_DIR}/sanitize.sql file."
    "exec fake-container /usr/bin/mysql --skip-column-names --batch --raw -e SELECT" "1" "tasks=closed last-fail=[FAIL] Unable to export the sanitized database to the .db-sanitized.sql file."
    "exec fake-container /usr/bin/mysqldump" "1" "tasks=closed last-fail=[FAIL] Unable to export the sanitized database to the .db-sanitized.sql file."
    "exec fake-container bash -c mysql_upgrade" "0" "tasks=closed last-fail=[FAIL] Unable to upgrade the database."
    "stop -t 600" "0" "tasks=closed last-fail=[FAIL] Unable to stop the database server."
    "cp" "0" "tasks=closed last-fail=[FAIL] Unable to copy the database files to the host."
    "stop fake-container" "0" "tasks=closed last-fail=[FAIL] Unable to stop and remove container fake-contain."
    "buildx" "0" "tasks=closed last-fail=[FAIL] Unable to build the image myorg/myimage:latest for the linux/amd64 platform(s) from the base image myorg/base:latest."
    "pull myorg/myimage" "0" "tasks=closed last-fail=[FAIL] Unable to pull the image myorg/myimage:latest."
    "run --user=1000" "0" "tasks=closed last-fail=[FAIL] Unable to start a container from the image myorg/myimage:latest."
    "exec --user=1000 fake-container /usr/bin/mysql --skip-column-names" "0" "tasks=closed last-fail=[FAIL] The image myorg/myimage:latest has no imported tables."
    "stop -t 600|rm -f -v" "0" "tasks=closed last-fail=[FAIL] Unable to remove container fake-contain."
  )
  dataprovider_run "seed_mariadb_task_results" 3 assert_output
}

seed_mariadb_task_results() {
  seed_task_results ./mariadb/seed.mariadb.sh "${1}" "${2}"
}

@test "Seeding prints a result for each task in order" {
  mock_docker="$(mock_command "docker")"
  mock_docker_seeding "${mock_docker}"

  cp "${BATS_TEST_DIRNAME}/fixtures/db.sql" "${BUILD_DIR}/db.sql"

  run seed_status_lines ./mariadb/seed.mariadb.sh
  assert_success
  assert_output "[INFO] Started database seeding.
[INFO] Stage 1: Import the database.
[TASK] Pull the base image myorg/base:latest.
[ OK ] Pulled the base image myorg/base:latest.
[TASK] Start a container from the image myorg/base:latest.
[ OK ] Started container fake-contain from the image myorg/base:latest.
[TASK] Import the database from the ${BUILD_DIR}/db.sql file.
[ OK ] Imported the database from the ${BUILD_DIR}/db.sql file.
[TASK] Upgrade the database.
[ OK ] Upgraded the database.
[TASK] Update the permissions of the database files.
[ OK ] Updated the permissions of the database files.
[TASK] Stop the database server.
[ OK ] Stopped the database server.
[TASK] Copy the database files to the host.
[ OK ] Copied the database files to the host.
[TASK] Stop and remove container fake-contain.
[ OK ] Stopped and removed container fake-contain.
[INFO] Stage 2: Build the image.
[TASK] Spread the database files across image layers.
[ OK ] Spread 0 bytes of database files across 1 image layer(s).
[TASK] Build the image myorg/myimage:latest for the linux/amd64 platform(s) from the base image myorg/base:latest.
[ OK ] Built the image myorg/myimage:latest for the linux/amd64 platform(s) from the base image myorg/base:latest.
[INFO] Stage 3: Test the image.
[TASK] Pull the image myorg/myimage:latest.
[ OK ] Pulled the image myorg/myimage:latest.
[TASK] Start a container from the image myorg/myimage:latest.
[ OK ] Started container fake-contain from the image myorg/myimage:latest.
[TASK] Check the imported database in the image myorg/myimage:latest.
[ OK ] Checked the imported database in the image myorg/myimage:latest.
[TASK] Stop and remove container fake-contain.
[ OK ] Stopped and removed container fake-contain.
[INFO] Finished database seeding."

  substep "Assert that only the owner can open the log directory."
  assert_equal ".logs" "$(find .logs -maxdepth 0 -perm 700)"
}

@test "Sanitization is validated and announced before seeding starts" {
  # Every Docker call fails, so seeding stops after printing its settings.
  mock_docker="$(mock_command "docker")"
  mock_set_status "${mock_docker}" 1

  cp "${BATS_TEST_DIRNAME}/fixtures/db.sql" "${BUILD_DIR}/db.sql"
  cp "${BATS_TEST_DIRNAME}/fixtures/sanitize.sql" "${BUILD_DIR}/sanitize.sql"
  echo "unrelated" >"${BUILD_DIR}/unrelated.sql"

  substep "Assert that a missing sanitization file stops seeding before any Docker call."
  run seed_with_sanitization "1" "${BUILD_DIR}/missing.sql" ""
  assert_failure
  assert_output_contains "Specified sanitization file ${BUILD_DIR}/missing.sql does not exist."
  assert_equal "0" "$(mock_get_call_num "${mock_docker}")"

  # Columns: the SANITIZE_PROCEED, SANITIZE_FILE and TMP_SANITIZED_DB_FILE
  # values and the expected output. An empty value leaves the default.
  # shellcheck disable=SC2034
  TEST_CASES=(
    "" "" "" "Sanitization: disabled; set SANITIZE_PROCEED=1 to sanitize the database before it is captured."
    "0" "${BUILD_DIR}/sanitize.sql" "" "Sanitization: disabled; set SANITIZE_PROCEED=1 to sanitize the database before it is captured."
    "true" "${BUILD_DIR}/sanitize.sql" "" "Sanitization: disabled; set SANITIZE_PROCEED=1 to sanitize the database before it is captured."
    "1" "${BUILD_DIR}/sanitize.sql" "" "Sanitization: enabled; the queries from ${BUILD_DIR}/sanitize.sql run before the database is captured."
    "1" "" "" "Specified sanitization file ./scripts/sanitize.sql does not exist."
    "1" "${BUILD_DIR}/missing.sql" "" "Specified sanitization file ${BUILD_DIR}/missing.sql does not exist."
    "1" "${BUILD_DIR}" "" "Specified sanitization file ${BUILD_DIR} does not exist."
    "0" "${BUILD_DIR}/missing.sql" "" "Sanitization: disabled; set SANITIZE_PROCEED=1 to sanitize the database before it is captured."
    "1" "${BUILD_DIR}/sanitize.sql" "db.sql" "Sanitized database export file db.sql already exists; remove it or set TMP_SANITIZED_DB_FILE to another path."
    "1" "${BUILD_DIR}/sanitize.sql" "${BUILD_DIR}/sanitize.sql" "Sanitized database export file ${BUILD_DIR}/sanitize.sql already exists; remove it or set TMP_SANITIZED_DB_FILE to another path."
    "1" "${BUILD_DIR}/sanitize.sql" "${BUILD_DIR}/unrelated.sql" "Sanitized database export file ${BUILD_DIR}/unrelated.sql already exists; remove it or set TMP_SANITIZED_DB_FILE to another path."
    "0" "${BUILD_DIR}/sanitize.sql" "${BUILD_DIR}/unrelated.sql" "Sanitization: disabled; set SANITIZE_PROCEED=1 to sanitize the database before it is captured."
  )
  dataprovider_run "seed_with_sanitization" 4

  substep "Assert that existing files at the export path were kept."
  assert_file_exists "${BUILD_DIR}/db.sql"
  assert_file_exists "${BUILD_DIR}/sanitize.sql"
  assert_file_contains "${BUILD_DIR}/unrelated.sql" "unrelated"
}

seed_with_sanitization() {
  SANITIZE_PROCEED="${1}" SANITIZE_FILE="${2}" TMP_SANITIZED_DB_FILE="${3}" ./mariadb/seed.mariadb.sh "${BUILD_DIR}/db.sql" "myorg/myimage"
}

@test "Seeding removes the sanitized export and the running container when it fails" {
  mock_docker="$(mock_command "docker")"
  # The output passes the system tables and import checks.
  mock_set_output "${mock_docker}" "user_variables users"
  # The dump call records the mode of the export it writes to. The call that
  # matches TEST_FAILING_CALL fails once the export exists.
  mock_set_side_effect "${mock_docker}" - <<'EOF'
if [[ "$*" == *mysqldump* ]]; then ls -l .db-sanitized.sql >export-mode.txt; fi
if [[ "$*" == *"${TEST_FAILING_CALL}"* ]] && [ -f .db-sanitized.sql ]; then exit 1; fi
EOF

  cp "${BATS_TEST_DIRNAME}/fixtures/db.sql" "${BUILD_DIR}/db.sql"
  cp "${BATS_TEST_DIRNAME}/fixtures/sanitize.sql" "${BUILD_DIR}/sanitize.sql"

  # Columns: the failing Docker call and the expected outcome.
  # shellcheck disable=SC2034
  TEST_CASES=(
    "mysqldump" "failure=export export=absent mode=owner-only container=removed"
    "until nc" "failure=service export=absent mode=owner-only container=removed"
  )
  dataprovider_run "seed_failing_at" 2
}

# Runs seeding with sanitization while the Docker call matching the argument
# fails, then prints which step failed and what the cleanup left behind.
seed_failing_at() {
  rm -f export-mode.txt

  local seed_output
  seed_output="$(SANITIZE_PROCEED=1 SANITIZE_FILE="${BUILD_DIR}/sanitize.sql" TEST_FAILING_CALL="${1}" ./mariadb/seed.mariadb.sh "${BUILD_DIR}/db.sql" "myorg/myimage" 2>&1)"

  local failure="none"
  if [[ ${seed_output} == *"Unable to export the sanitized database to the .db-sanitized.sql file."* ]]; then
    failure="export"
  elif [[ ${seed_output} == *"The database server did not start in container"* ]]; then
    failure="service"
  fi

  local export_state="absent"
  if [ -e .db-sanitized.sql ]; then
    export_state="present"
  fi

  local mode="unknown"
  if grep -q -- "^-rw-------" export-mode.txt 2>/dev/null; then
    mode="owner-only"
  fi

  local container="kept"
  if [[ "$(mock_get_call_args "${mock_docker}")" == "rm -f -v "* ]]; then
    container="removed"
  fi

  echo "failure=${failure} export=${export_state} mode=${mode} container=${container}"
}

@test "Host platform is detected from the machine architecture" {
  # Every Docker call fails, so seeding stops after printing its settings.
  mock_docker="$(mock_command "docker")"
  mock_set_status "${mock_docker}" 1
  mock_uname="$(mock_command "uname")"

  cp "${BATS_TEST_DIRNAME}/fixtures/db.sql" "${BUILD_DIR}/db.sql"

  # Columns: the 'uname -m' output and the expected output.
  # shellcheck disable=SC2034
  TEST_CASES=(
    "x86_64" "Host platform: linux/amd64"
    "arm64" "Host platform: linux/arm64"
    "aarch64" "Host platform: linux/arm64"
    "riscv64" "Host platform: linux/riscv64"
  )
  dataprovider_run "seed_on_machine" 2
}

seed_on_machine() {
  mock_set_output "${mock_uname}" "${1}"
  ./mariadb/seed.mariadb.sh "${BUILD_DIR}/db.sql" "myorg/myimage"
}

@test "Destination platform defaults to DOCKER_DEFAULT_PLATFORM, then the host platform" {
  # Every Docker call fails, so seeding stops after printing its settings.
  mock_docker="$(mock_command "docker")"
  mock_set_status "${mock_docker}" 1
  mock_uname="$(mock_command "uname")"

  cp "${BATS_TEST_DIRNAME}/fixtures/db.sql" "${BUILD_DIR}/db.sql"

  # Columns: DESTINATION_PLATFORMS, DOCKER_DEFAULT_PLATFORM, the 'uname -m'
  # output and the expected output.
  # shellcheck disable=SC2034
  TEST_CASES=(
    "" "" "x86_64" "Destination platform(s): linux/amd64"
    "" "" "arm64" "Destination platform(s): linux/arm64"
    "" "linux/amd64" "arm64" "Destination platform(s): linux/amd64"
    "" "linux/arm64" "x86_64" "Destination platform(s): linux/arm64"
    "linux/arm64" "" "x86_64" "Destination platform(s): linux/arm64"
    "linux/amd64,linux/arm64" "linux/amd64" "arm64" "Destination platform(s): linux/amd64,linux/arm64"
  )
  dataprovider_run "seed_for_platforms" 4
}

seed_for_platforms() {
  mock_set_output "${mock_uname}" "${3}"
  DESTINATION_PLATFORMS="${1}" DOCKER_DEFAULT_PLATFORM="${2}" ./mariadb/seed.mariadb.sh "${BUILD_DIR}/db.sql" "myorg/myimage"
}

@test "Database checks in a container require the system tables and any imported table" {
  mock_docker="$(mock_command "docker")"
  # The system tables check prints TEST_SYSTEM_TABLES and the import check
  # prints TEST_TABLES. The 'docker cp' mock copies nothing, so seeding that
  # passes both checks stops later in Stage 1.
  mock_set_side_effect "${mock_docker}" - <<'EOF'
if [ "${1}" = "run" ]; then
  echo "fake-container"
elif [[ "$*" == *"SHOW TABLES FROM"* ]]; then
  echo "${TEST_SYSTEM_TABLES}"
elif [[ "$*" == *"SHOW TABLES;"* ]]; then
  echo "${TEST_TABLES}"
fi
EOF

  cp "${BATS_TEST_DIRNAME}/fixtures/db.sql" "${BUILD_DIR}/db.sql"

  # Columns: the tables the system tables check and the import check list,
  # and the expected output.
  # shellcheck disable=SC2034
  TEST_CASES=(
    "" "users" "[FAIL] The database system tables are not present in container fake-contain."
    "user_variables" "" "[FAIL] The ${BUILD_DIR}/db.sql file created no tables in container fake-contain."
    "user_variables" "users" "[ OK ] Imported the database from the ${BUILD_DIR}/db.sql file."
    "user_variables" "categories" "[ OK ] Imported the database from the ${BUILD_DIR}/db.sql file."
  )
  dataprovider_run "seed_with_tables" 3
}

seed_with_tables() {
  TEST_SYSTEM_TABLES="${1}" TEST_TABLES="${2}" ./mariadb/seed.mariadb.sh "${BUILD_DIR}/db.sql" "myorg/myimage"
}

@test "Seeding stops when .dockerignore cannot be moved or restored" {
  # Every Docker call fails, so seeding stops at the base image pull.
  mock_docker="$(mock_command "docker")"
  mock_set_status "${mock_docker}" 1

  cp "${BATS_TEST_DIRNAME}/fixtures/db.sql" "${BUILD_DIR}/db.sql"
  echo ".db-structure" >.dockerignore

  step "Assert that seeding stops when .dockerignore is not moved."
  # The 'mv' mock succeeds without moving anything.
  mock_command "mv" >/dev/null
  run ./mariadb/seed.mariadb.sh "${BUILD_DIR}/db.sql" "myorg/myimage"
  assert_failure
  assert_output_contains "Unable to move .dockerignore to .dockerignore.bak."
  assert_file_exists .dockerignore

  step "Assert that seeding reports a .dockerignore that is not restored."
  # The 'mv' mock moves .dockerignore away, then succeeds without restoring it.
  mock_mv="$(mock_command "mv")"
  mock_set_side_effect "${mock_mv}" - 1 <<'EOF'
command -p mv "$@"
EOF
  mock_set_status "${mock_mv}" 0 2
  run ./mariadb/seed.mariadb.sh "${BUILD_DIR}/db.sql" "myorg/myimage"
  assert_failure
  assert_output_contains "Unable to restore .dockerignore from .dockerignore.bak."
  assert_file_exists .dockerignore.bak
}

@test "Container logs are streamed when LOG_IS_VERBOSE is set" {
  mock_docker="$(mock_command "docker")"
  # Every other call prints what the system tables and import checks look for.
  mock_set_side_effect "${mock_docker}" - <<'EOF'
case "${1}" in
  run) echo "fake-container" ;;
  logs) echo "Fake container log line." ;;
  *) echo "user_variables users" ;;
esac
EOF

  cp "${BATS_TEST_DIRNAME}/fixtures/db.sql" "${BUILD_DIR}/db.sql"

  # The 'docker cp' mock copies nothing, so seeding stops in Stage 1 after the
  # container logs were collected.
  run env LOG_IS_VERBOSE=1 ./mariadb/seed.mariadb.sh "${BUILD_DIR}/db.sql" "myorg/myimage"
  assert_failure
  assert_output_contains "The copied database files have no 'mysql' system database."
  assert_output_contains "Fake container log line."
  assert_output_contains "No logs available to display."
  assert_file_contains ".logs/fake-container.log" "Fake container log line."
}

@test "Export errors are logged and shown with and without LOG_IS_VERBOSE" {
  mock_docker="$(mock_command "docker")"
  # The export fails with an error, and every other call prints what the
  # system tables and import checks look for.
  mock_set_side_effect "${mock_docker}" - <<'EOF'
if [[ "$*" == *mysqldump* ]]; then
  echo "Fake export error." >&2
  exit 1
fi
case "${1}" in
  run) echo "fake-container" ;;
  *) echo "user_variables users" ;;
esac
EOF

  cp "${BATS_TEST_DIRNAME}/fixtures/db.sql" "${BUILD_DIR}/db.sql"
  cp "${BATS_TEST_DIRNAME}/fixtures/sanitize.sql" "${BUILD_DIR}/sanitize.sql"

  substep "Assert that the failure cleanup prints the export log."
  run env SANITIZE_PROCEED=1 SANITIZE_FILE="${BUILD_DIR}/sanitize.sql" ./mariadb/seed.mariadb.sh "${BUILD_DIR}/db.sql" "myorg/myimage"
  assert_failure
  assert_output_contains "[FAIL] Unable to export the sanitized database to the .db-sanitized.sql file."
  assert_output_contains "--- Displaying .logs/export.log ---"
  assert_output_contains "Fake export error."

  substep "Assert that verbose seeding prints the export error as it happens."
  run env LOG_IS_VERBOSE=1 SANITIZE_PROCEED=1 SANITIZE_FILE="${BUILD_DIR}/sanitize.sql" ./mariadb/seed.mariadb.sh "${BUILD_DIR}/db.sql" "myorg/myimage"
  assert_failure
  assert_output_contains "Fake export error."
  assert_output_contains "[FAIL] Unable to export the sanitized database to the .db-sanitized.sql file."
  assert_file_contains ".logs/export.log" "Fake export error."
}

@test "Database files are spread across image layers by size" {
  mock_docker="$(mock_command "docker")"
  mock_docker_database_files "${mock_docker}"

  cp "${BATS_TEST_DIRNAME}/fixtures/db.sql" "${BUILD_DIR}/db.sql"

  substep "Assert that the layers and their sizes are reported."
  run env DB_LAYERS=2 ./mariadb/seed.mariadb.sh "${BUILD_DIR}/db.sql" "myorg/myimage"
  assert_success
  assert_output_contains "Layer 1: 5000 bytes in 3 files."
  assert_output_contains "Layer 2: 5000 bytes in 2 files."
  assert_output_contains "Spread 10000 bytes of database files across 2 image layer(s)."

  # Columns: the DB_LAYERS and DB_LAYER_SIZE values and the expected files of
  # each layer and Dockerfile. An empty value leaves the default.
  # shellcheck disable=SC2034
  TEST_CASES=(
    "" "" "1=drupal/a b.ibd,drupal/cache.ibd,drupal/node.ibd,drupal/users.ibd,mysql/empty.ibd copies=1 other=0 empty-dir=layer-1 group-rw=yes dirs=770"
    "1" "" "1=drupal/a b.ibd,drupal/cache.ibd,drupal/node.ibd,drupal/users.ibd,mysql/empty.ibd copies=1 other=0 empty-dir=layer-1 group-rw=yes dirs=770"
    "2" "" "1=drupal/a b.ibd,drupal/node.ibd,mysql/empty.ibd 2=drupal/cache.ibd,drupal/users.ibd copies=1,2 other=0 empty-dir=layer-1 group-rw=yes dirs=770"
    "3" "" "1=drupal/node.ibd 2=drupal/users.ibd,mysql/empty.ibd 3=drupal/a b.ibd,drupal/cache.ibd copies=1,2,3 other=0 empty-dir=layer-1 group-rw=yes dirs=770"
    "8" "" "1=drupal/node.ibd 2=drupal/users.ibd 3=drupal/cache.ibd 4=drupal/a b.ibd 5=mysql/empty.ibd copies=1,2,3,4,5 other=0 empty-dir=layer-1 group-rw=yes dirs=770"
    "auto" "10000" "1=drupal/a b.ibd,drupal/cache.ibd,drupal/node.ibd,drupal/users.ibd,mysql/empty.ibd copies=1 other=0 empty-dir=layer-1 group-rw=yes dirs=770"
    "auto" "4000" "1=drupal/node.ibd 2=drupal/users.ibd,mysql/empty.ibd 3=drupal/a b.ibd,drupal/cache.ibd copies=1,2,3 other=0 empty-dir=layer-1 group-rw=yes dirs=770"
    "auto" "3000" "1=drupal/node.ibd 2=drupal/users.ibd 3=drupal/cache.ibd 4=drupal/a b.ibd,mysql/empty.ibd copies=1,2,3,4 other=0 empty-dir=layer-1 group-rw=yes dirs=770"
    "auto" "1" "1=drupal/node.ibd 2=drupal/users.ibd 3=drupal/cache.ibd 4=drupal/a b.ibd 5=mysql/empty.ibd copies=1,2,3,4,5 other=0 empty-dir=layer-1 group-rw=yes dirs=770"
    "0" "" "seeding failed"
  )
  dataprovider_run "seed_mariadb_with_layers" 3 assert_output
}

seed_mariadb_with_layers() {
  seed_with_layers ./mariadb/seed.mariadb.sh "${1}" "${2}"
}

@test "Seeding stops when the database files cannot be spread across layers" {
  mock_docker="$(mock_command "docker")"
  # 'docker cp' creates 2 files in a directory that cannot be written, so the
  # file that goes to layer 2 cannot be moved out of it.
  mock_set_side_effect "${mock_docker}" - <<'EOF'
case "${1}" in
  run) echo "fake-container" ;;
  cp)
    mkdir -p .db-structure/layer-1/mysql .db-structure/layer-1/drupal
    head -c 2000 /dev/zero >.db-structure/layer-1/drupal/node.ibd
    head -c 1000 /dev/zero >.db-structure/layer-1/drupal/users.ibd
    chmod a-w .db-structure/layer-1/drupal
    ;;
  *) echo "user_variables users" ;;
esac
EOF

  cp "${BATS_TEST_DIRNAME}/fixtures/db.sql" "${BUILD_DIR}/db.sql"

  run env DB_LAYERS=2 ./mariadb/seed.mariadb.sh "${BUILD_DIR}/db.sql" "myorg/myimage"
  chmod -R u+w .db-structure
  assert_failure
  assert_output_contains "[TASK] Spread the database files across image layers."
  assert_output_contains "[FAIL] Unable to spread the database files across image layers."
  assert_output_not_contains "[TASK] Build the image"
}

@test "Layer settings are validated before seeding starts" {
  # Every Docker call fails, so seeding stops after printing its settings.
  mock_docker="$(mock_command "docker")"
  mock_set_status "${mock_docker}" 1

  cp "${BATS_TEST_DIRNAME}/fixtures/db.sql" "${BUILD_DIR}/db.sql"

  substep "Assert that an invalid layer count stops seeding before any Docker call."
  run env DB_LAYERS=0 ./mariadb/seed.mariadb.sh "${BUILD_DIR}/db.sql" "myorg/myimage"
  assert_failure
  assert_output_contains "DB_LAYERS should be 'auto' or a number from 1 to 64."
  assert_equal "0" "$(mock_get_call_num "${mock_docker}")"

  # Columns: the DB_LAYERS and DB_LAYER_SIZE values and the expected output.
  # An empty value leaves the default.
  # shellcheck disable=SC2034
  TEST_CASES=(
    "" "" "Started database seeding."
    "1" "" "Started database seeding."
    "64" "" "Started database seeding."
    "auto" "1" "Started database seeding."
    "auto" "9999999999999999" "Started database seeding."
    "0" "" "DB_LAYERS should be 'auto' or a number from 1 to 64."
    "-1" "" "DB_LAYERS should be 'auto' or a number from 1 to 64."
    "04" "" "DB_LAYERS should be 'auto' or a number from 1 to 64."
    "65" "" "DB_LAYERS should be 'auto' or a number from 1 to 64."
    "100" "" "DB_LAYERS should be 'auto' or a number from 1 to 64."
    "1.5" "" "DB_LAYERS should be 'auto' or a number from 1 to 64."
    "AUTO" "" "DB_LAYERS should be 'auto' or a number from 1 to 64."
    "auto" "0" "DB_LAYER_SIZE should be a positive number of bytes."
    "auto" "-1" "DB_LAYER_SIZE should be a positive number of bytes."
    "auto" "512M" "DB_LAYER_SIZE should be a positive number of bytes."
    "auto" "10000000000000000" "DB_LAYER_SIZE should be a positive number of bytes."
  )
  dataprovider_run "seed_mariadb_with_layer_settings" 3
}

seed_mariadb_with_layer_settings() {
  DB_LAYERS="${1}" DB_LAYER_SIZE="${2}" ./mariadb/seed.mariadb.sh "${BUILD_DIR}/db.sql" "myorg/myimage"
}
