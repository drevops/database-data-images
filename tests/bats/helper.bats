#!/usr/bin/env bats
#
# tests/bats/node_modules/.bin/bats --tap tests/bats/helper.bats
#
# shellcheck disable=SC2030,SC2031

load _helper

@test "host_platform maps the machine architecture to a Docker platform" {
  mock_uname="$(mock_command "uname")"

  # Columns: the 'uname -m' output and the expected platform.
  # shellcheck disable=SC2034
  TEST_CASES=(
    "x86_64" "linux/amd64"
    "arm64" "linux/arm64"
    "aarch64" "linux/arm64"
    "riscv64" "linux/riscv64"
  )
  dataprovider_run "host_platform_on_machine" 2
}

host_platform_on_machine() {
  mock_set_output "${mock_uname}" "${1}"
  host_platform
}

@test "wait_mysql prints the container logs and fails when MySQL does not start" {
  mock_docker="$(mock_command "docker")"
  # The port check fails, and the logs call that follows prints a log line.
  mock_set_status "${mock_docker}" 1 1
  mock_set_output "${mock_docker}" "Fake container log line." 2

  run wait_mysql "fake-container"
  assert_failure
  assert_output_contains "Fake container log line."
  assert_equal "logs fake-container" "$(mock_get_call_args "${mock_docker}" 2)"
}

@test "check_task_results reports a task without a result and a result without a task" {
  # Columns: the seed script output and the expected check.
  # shellcheck disable=SC2034
  TEST_CASES=(
    $'[TASK] Pull.\n[ OK ] Pulled.' "tasks=closed"
    $'[INFO] Stage.\n[TASK] Pull.\n       Note.\n[FAIL] Unable to pull.\n[INFO] Failed.' "tasks=closed"
    $'[TASK] Pull.\n[TASK] Start.' "unclosed: [TASK] Pull."
    $'[TASK] Pull.\n[INFO] Stage.' "unclosed: [TASK] Pull."
    $'[TASK] Pull.' "unclosed: [TASK] Pull."
    $'[ OK ] Pulled.' "orphan: [ OK ] Pulled."
    $'[TASK] Pull.\n[ OK ] Pulled.\n[FAIL] Unable to pull.' "orphan: [FAIL] Unable to pull."
  )
  dataprovider_run "check_task_results" 2 assert_output
}

@test "seed_copy_calls prints the call before the copy and counts read locks" {
  mock_docker="$(mock_command "docker")"

  cat >"${BUILD_DIR}/copy.sh" <<'EOF'
#!/usr/bin/env bash
docker exec fake-container /usr/bin/mysql -e "FLUSH TABLES WITH READ LOCK;"
docker cp fake-container:/home/db-data/. .db-structure/layer-1/
EOF
  cat >"${BUILD_DIR}/no-copy.sh" <<'EOF'
#!/usr/bin/env bash
docker stop -t 600 fake-container
EOF
  chmod +x "${BUILD_DIR}/copy.sh" "${BUILD_DIR}/no-copy.sh"

  run seed_copy_calls "${BUILD_DIR}/copy.sh" "${mock_docker}"
  assert_success
  assert_output "before-copy=exec fake-container /usr/bin/mysql -e FLUSH TABLES WITH READ LOCK; locks=1"

  run seed_copy_calls "${BUILD_DIR}/no-copy.sh" "${mock_docker}"
  assert_success
  assert_output "before-copy=missing locks=0"
}
