#!/usr/bin/env bash
##
# @file
# Bats test helpers.
#
# shellcheck disable=SC2119,SC2120
#
# Run with "--verbose-run" to see debug output.
#

################################################################################
#                       BATS HOOK IMPLEMENTATIONS                              #
################################################################################

setup() {
  # For a list of available variables see:
  # @see https://bats-core.readthedocs.io/en/stable/writing-tests.html#special-variables

  export BATS_LIB_PATH="${BATS_TEST_DIRNAME}/node_modules"

  bats_load_library bats-helpers

  mock_setup

  CUR_DIR="$(pwd)"
  export CUR_DIR

  # BUILD_DIR receives this repository at its last commit, so local changes
  # must be committed before the tests see them.
  export BUILD_DIR="${BUILD_DIR:-"${BATS_TEST_TMPDIR//\/\//\/}/drevops-database-data-images-$(date +%s)"}"
  fixture_prepare_dir "${BUILD_DIR}"

  # Copy code at the last commit.
  export BATS_HELPERS_FIXTURE_EXPORT_CODEBASE_ENABLED=1
  fixture_export_codebase "${BUILD_DIR}" "${CUR_DIR}"

  # LCOV_EXCL_START
  if [ "${BATS_VERBOSE_RUN-}" = "1" ]; then
    debug "BUILD_DIR: ${BUILD_DIR}"
  fi
  # LCOV_EXCL_STOP

  DOCKER_DEFAULT_PLATFORM="${DOCKER_DEFAULT_PLATFORM:-$(host_platform)}"
  export DOCKER_DEFAULT_PLATFORM
  step "Using ${DOCKER_DEFAULT_PLATFORM} platform architecture."

  # The buildx driver cannot build multi-platform images on some OSes (like
  # macOS), so the default is a single platform.
  export BUILDX_PLATFORMS="${DOCKER_DEFAULT_PLATFORM}"
  step "Building for ${BUILDX_PLATFORMS} platforms."
  export DOCKER_BUILDKIT=1

  # Seed script output is checked by its plain status tags.
  export TERM_NO_COLOR=1

  export TEST_DOCKER_TAG_PREFIX="bats-test-"
  TEST_DOCKER_TAG="${TEST_DOCKER_TAG_PREFIX}$(random_string_lower)"
  export TEST_DOCKER_TAG

  # Seeding tests push to this repository, so it must accept the current login.
  export TEST_DOCKER_REPOSITORY="${TEST_DOCKER_REPOSITORY:-drevops/db-data-test}"

  # A test that must operate outside BUILD_DIR changes directory explicitly.
  pushd "${BUILD_DIR}" >/dev/null || exit 1
}

teardown() {
  # An empty tag would make both filters match every container and image.
  if [ -n "${TEST_DOCKER_TAG:-}" ]; then
    docker ps --all --format "{{.ID}}\t{{.Image}}" | grep ":${TEST_DOCKER_TAG}" | awk '{print $1}' | xargs docker rm -f -v || true
    docker images --format "{{.Repository}}:{{.Tag}}" | grep ":${TEST_DOCKER_TAG}" | xargs docker rmi -f || true
  fi

  popd >/dev/null || cd "${CUR_DIR}" || exit 1
}

step() {
  debug ""
  # The prefix differs from the command prefix in the SUT to ease debugging.
  debug "**> STEP: ${1}"
}

substep() {
  debug ""
  debug "  > ${1}"
}

# Run bats with `--tap` option to debug the output.
debug() {
  echo "${1}" >&3
}

random_string_lower() {
  local len="${1:-8}"
  local ret=""

  # Each chunk is bounded so the pipeline terminates on EOF. An unbounded
  # stream stops only on SIGPIPE, and hangs forever where SIGPIPE is ignored.
  while [ "${#ret}" -lt "${len}" ]; do
    ret="${ret}$(head -c 1024 /dev/urandom | env LC_ALL=C tr -dc 'a-z0-9')"
  done

  echo "${ret:0:len}"
}

wait_mysql() {
  local cid="${1?Missing container ID}"
  substep "Wait for mysql to start in container ${cid}."
  # The MySQL image has no 'nc', so the port check uses Bash's '/dev/tcp'.
  if ! docker exec --user 1000 -i "${cid}" bash -c "until (exec 3<>/dev/tcp/localhost/3306) 2>/dev/null; do sleep 1; echo -n .; done; echo" >&3; then
    docker logs "${cid}"
    exit 1
  fi
}

# Asserts that the image in the first argument holds the database files in the
# number of layers in the second argument, above the base image layers, and
# that every file has group 0 with group read and write.
assert_database_layers() {
  local image="${1?Missing image}"
  local count="${2?Missing layer count}"

  substep "Assert that the database files are in ${count} layer(s) on top of the base image."
  local history
  history="$(docker history --no-trunc --format '{{.CreatedBy}}' "${image}")"
  assert_equal "${count}" "$(echo "${history}" | grep -c "/home/db-data/")"
  assert_equal "${count}" "$(echo "${history}" | head -n "${count}" | grep -c "COPY .*\.db-structure/layer-[0-9]*/ /home/db-data/")"

  substep "Assert that every database file has group 0 with group read and write."
  run docker run --rm --user 0 --entrypoint find "${image}" /home/db-data "(" ! -group 0 -o -type f ! -perm -g+rw ")" -print
  assert_success
  assert_output ""
}

# Sets the Docker mock in the argument to let seeding finish. 'docker cp'
# creates 5 database files of 4000, 3000, 2000, 1000 and 0 bytes and an empty
# directory, and 'docker buildx' saves its Dockerfile to Dockerfile.seed.
mock_docker_database_files() {
  mock_set_side_effect "${1}" - <<'EOF'
case "${1}" in
  run) echo "fake-container" ;;
  cp)
    mkdir -p .db-structure/layer-1/mysql .db-structure/layer-1/drupal/empty
    head -c 4000 /dev/zero >.db-structure/layer-1/drupal/node.ibd
    head -c 3000 /dev/zero >.db-structure/layer-1/drupal/users.ibd
    head -c 2000 /dev/zero >.db-structure/layer-1/drupal/cache.ibd
    head -c 1000 /dev/zero >".db-structure/layer-1/drupal/a b.ibd"
    touch .db-structure/layer-1/mysql/empty.ibd
    ;;
  buildx) cat >Dockerfile.seed ;;
  *) echo "user_variables users" ;;
esac
EOF
}

# Runs the seed script in the first argument with the DB_LAYERS and
# DB_LAYER_SIZE values in the other arguments, then prints the files of each
# layer, the layers the Dockerfile copies, the count of other Dockerfile
# lines, and whether the permissions match those set by '/bin/fix-permissions'.
seed_with_layers() {
  rm -rf .db-structure Dockerfile.seed

  if ! DB_LAYERS="${2}" DB_LAYER_SIZE="${3}" "${1}" "${BUILD_DIR}/db.sql" "myorg/myimage" >/dev/null 2>&1; then
    echo "seeding failed"
    return
  fi

  local summary=""
  local dir
  for dir in .db-structure/layer-*; do
    summary+="${dir##*/layer-}=$(cd "${dir}" && find . -type f | sed 's|^\./||' | LC_ALL=C sort | paste -sd, -) "
  done

  local copies
  copies="$(sed -n 's|^COPY --chown=mysql:0 \.db-structure/layer-\([0-9]*\)/ /home/db-data/$|\1|p' Dockerfile.seed | paste -sd, -)"

  local other_lines
  other_lines="$(grep -c -v -e '^ARG BASE_IMAGE$' -e '^FROM ' -e '^COPY --chown=mysql:0 ' Dockerfile.seed || true)"

  local empty_dir="missing"
  if [ -d .db-structure/layer-1/drupal/empty ]; then
    empty_dir="layer-1"
  fi

  local group_rw="yes"
  if [ -n "$(find .db-structure -type f ! -perm -g+rw)" ]; then
    group_rw="no"
  fi

  local dirs="770"
  if [ -n "$(find .db-structure -mindepth 1 -path .db-structure/layer-1 -prune -o -type d ! -perm 770 -print)" ]; then
    dirs="other"
  fi

  echo "${summary}copies=${copies} other=${other_lines} empty-dir=${empty_dir} group-rw=${group_rw} dirs=${dirs}"
}

# Sets the Docker mock in the argument to let seeding finish. A call whose
# arguments start with 1 of the '|'-separated prefixes in TEST_FAILING_CALL
# fails, 'docker cp' creates the data directory that Stage 1 checks for, and
# other calls print what the database checks look for.
mock_docker_seeding() {
  mock_set_side_effect "${1}" - <<'EOF'
IFS='|' read -r -a failing_calls <<<"${TEST_FAILING_CALL:-}"
for failing_call in "${failing_calls[@]}"; do
  if [ -n "${failing_call}" ] && [[ "$*" == "${failing_call}"* ]]; then exit 1; fi
done
case "${1}" in
  run) echo "fake-container" ;;
  cp) mkdir -p .db-structure/layer-1/mysql ;;
  pull) ;;
  *) echo "user_variables users" ;;
esac
EOF
}

# Runs the seed script in the first argument to 'myorg/myimage' with the
# Docker mock in the second argument, while pulling the image in the third
# argument fails. Prints the outcome and the Docker calls that follow the
# image build, up to the first 'docker exec'.
seed_stage3_calls() {
  local first_call
  first_call="$(($(mock_get_call_num "${2}") + 1))"

  local failing_call=""
  if [ -n "${3}" ]; then
    failing_call="pull ${3}"
  fi

  local status="success"
  TEST_FAILING_CALL="${failing_call}" "${1}" "${BUILD_DIR}/db.sql" "myorg/myimage" >/dev/null 2>&1 || status="failure"

  local calls=()
  local built=0
  local n args
  for ((n = first_call; n <= $(mock_get_call_num "${2}"); n++)); do
    args="$(mock_get_call_args "${2}" "${n}")"

    if [ "${built}" = "0" ]; then
      [[ ${args} == "buildx build "* ]] && built=1
      continue
    fi

    [[ ${args} == "exec "* ]] && break
    calls+=("${args}")
  done

  local joined
  joined="$(printf '%s;' "${calls[@]}")"
  echo "status=${status} calls=${joined%;}"
}

# Runs the seed script in the first argument to 'myorg/myimage' with the
# Docker mock in the second argument. Prints the Docker call made right before
# the data directory is copied, and the count of earlier calls that take a
# read lock.
seed_copy_calls() {
  local first_call
  first_call="$(($(mock_get_call_num "${2}") + 1))"

  "${1}" "${BUILD_DIR}/db.sql" "myorg/myimage" >/dev/null 2>&1 || true

  local previous="none"
  local locks=0
  local n args
  for ((n = first_call; n <= $(mock_get_call_num "${2}"); n++)); do
    args="$(mock_get_call_args "${2}" "${n}")"

    if [[ ${args} == "cp fake-container:/home/db-data/. "* ]]; then
      echo "before-copy=${previous} locks=${locks}"
      return
    fi

    if [[ ${args} == *"READ LOCK"* ]]; then
      locks=$((locks + 1))
    fi

    previous="${args}"
  done

  echo "before-copy=missing locks=${locks}"
}

# Checks the seed script output in the first argument. Prints the first status
# line that breaks the task structure: a result with no task open, or a task
# or stage heading while another task is open. Prints 'tasks=closed' when
# every task ends with 1 result.
check_task_results() {
  local open=""
  local line

  while IFS= read -r line; do
    case "${line}" in
      "[TASK] "* | "[INFO] "*)
        if [ -n "${open}" ]; then
          echo "unclosed: ${open}"
          return
        fi

        [[ ${line} == "[TASK] "* ]] && open="${line}"
        ;;
      "[ OK ] "* | "[FAIL] "*)
        if [ -z "${open}" ]; then
          echo "orphan: ${line}"
          return
        fi

        open=""
        ;;
    esac
  done <<<"${1}"

  if [ -n "${open}" ]; then
    echo "unclosed: ${open}"
    return
  fi

  echo "tasks=closed"
}

# Runs the seed script in the first argument to 'myorg/myimage' with the
# Docker mock from 'mock_docker_seeding', while Docker calls that start with
# the second argument fail and SANITIZE_PROCEED is the third argument. Prints
# the task structure check and the last '[FAIL]' line.
seed_task_results() {
  local output
  output="$(TEST_FAILING_CALL="${2}" SANITIZE_PROCEED="${3}" SANITIZE_FILE="${BUILD_DIR}/sanitize.sql" BASE_IMAGE="myorg/base:latest" DESTINATION_PLATFORMS="linux/amd64" "${1}" "${BUILD_DIR}/db.sql" "myorg/myimage" 2>&1)" || true

  local last_fail
  last_fail="$(grep '^\[FAIL\] ' <<<"${output}" | tail -n 1)"

  echo "$(check_task_results "${output}") last-fail=${last_fail:-none}"
}

# Runs the seed script in the first argument to 'myorg/myimage' with the
# Docker mock from 'mock_docker_seeding', and prints its status lines.
seed_status_lines() {
  BASE_IMAGE="myorg/base:latest" DESTINATION_PLATFORMS="linux/amd64" "${1}" "${BUILD_DIR}/db.sql" "myorg/myimage" 2>&1 | grep '^\['
}

host_platform() {
  case "$(uname -m)" in
    x86_64) echo "linux/amd64" ;;
    arm64 | aarch64) echo "linux/arm64" ;;
    *) echo "linux/$(uname -m)" ;;
  esac
}
