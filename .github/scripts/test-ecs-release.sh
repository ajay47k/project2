#!/usr/bin/env bash

if [[ "${1:-}" == --fixtures ]]; then
  aws() {
    case "$2" in
      list-service-deployments)
        local status=SUCCESSFUL
        if [[ "$TEST_CASE" == split-image ]] && [[ ! -s "$TEST_TRACE" ]]; then
          status=IN_PROGRESS
        fi
        printf '%s\n' "$status" >> "$TEST_TRACE"
        jq -n --arg status "$status" '{status:$status,serviceDeploymentArn:"deployment",targetServiceRevisionArn:"revision"}'
        ;;
      describe-service-revisions)
        local image="$TEST_REPOSITORY" digest="$TEST_DIGEST"
        [[ "$TEST_CASE" != wrong-repository ]] || image="$image-other"
        [[ "$TEST_CASE" != contradictory-digest ]] || image="$image@$digest"
        case "$TEST_CASE" in
          wrong-digest|contradictory-digest) digest="$TEST_OTHER_DIGEST" ;;
        esac
        jq -n --arg image "$image" --arg digest "$digest" '{serviceRevisions:[{serviceRevisionArn:"revision",containerImages:[{image:$image,imageDigest:$digest}]}]}'
        ;;
      *) return 99 ;;
    esac
  }

  sleep() {
    [[ "$1" == 15 ]] || return 99
    printf 'waited for ECS\n' >> "$TEST_TRACE"
  }

  curl() {
    [[ "${!#}" == https://example.test/ ]] || return 99
    printf 'checked HTTPS\n' >> "$TEST_TRACE"
    printf 'Hello from inside a Docker Container!\n'
  }
  return
fi

set -euo pipefail
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export TEST_REPOSITORY=123456789012.dkr.ecr.us-east-2.amazonaws.com/simple-flask-app
export TEST_DIGEST=sha256:1111111111111111111111111111111111111111111111111111111111111111
export TEST_OTHER_DIGEST=sha256:2222222222222222222222222222222222222222222222222222222222222222
export TEST_TRACE
TEST_TRACE="$(mktemp)"
trap 'rm -f -- "$TEST_TRACE"' EXIT

run_case() {
  : > "$TEST_TRACE"
  TEST_CASE="$1" "$BASH" -c 'source "$1" --fixtures; source "$2" cluster service verify "$3" example.test' \
    _ "$script_dir/test-ecs-release.sh" "$script_dir/ecs-release.sh" "$TEST_REPOSITORY@$TEST_DIGEST"
}

run_case split-image
test "$(cat "$TEST_TRACE")" = $'IN_PROGRESS\nwaited for ECS\nSUCCESSFUL\nchecked HTTPS'

for rejected_case in wrong-digest wrong-repository contradictory-digest; do
  if output="$(run_case "$rejected_case" 2>&1)"; then
    printf 'ECS verification accepted %s\n' "$rejected_case" >&2
    exit 1
  fi
  [[ "$output" == "Could not confirm ECS revision revision uses $TEST_REPOSITORY@$TEST_DIGEST" ]]
  test "$(cat "$TEST_TRACE")" = SUCCESSFUL
done

printf 'ECS release verification checks passed.\n'
