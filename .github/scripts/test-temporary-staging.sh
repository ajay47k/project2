#!/usr/bin/env bash

if [[ "${1:-}" == --fixtures ]]; then
  aws() {
    case "$2" in
      describe-clusters)
        if [[ "$TEST_CASE" == create || -s "$APPLIED_MARKER" ]]; then
          echo '{"clusters":[]}'
        else
          echo '{"clusters":[{"status":"ACTIVE","clusterName":"project2-stage-123-2","tags":[{"key":"Project2Run","value":"123-2"}]}]}'
        fi
        ;;
      describe-services)
        echo '{"services":[{"status":"ACTIVE","serviceName":"project2-stage-123-2","tags":[{"key":"Project2Run","value":"123-2"}]}]}'
        ;;
      *) return 99 ;;
    esac
  }

  terraform() {
    case "$1" in
      plan) [[ "$2" == '-destroy' ]] ;;
      apply)
        [[ "$*" == 'apply -input=false -lock-timeout=5m staging-destroy.tfplan' ]] || return 98
        printf 'applied\n' > "$APPLIED_MARKER"
        ;;
      show)
        if [[ "$#" -eq 2 ]]; then
          if [[ "$TEST_CASE" == orphan ]]; then
            echo '{"values":{"root_module":{"resources":[{"address":"aws_ecs_cluster.staging","mode":"managed"}]}}}'
          else
            echo '{"values":{"root_module":{"resources":[{"address":"aws_ecs_cluster.staging","mode":"managed"},{"address":"aws_ecs_express_gateway_service.staging","mode":"managed"}]}}}'
          fi
        elif [[ "$3" == staging.tfplan ]]; then
          jq -n '{resource_changes:[
            {mode:"managed",address:"aws_ecs_cluster.staging",change:{actions:["create"],after:{name:"project2-stage-123-2",tags:{Project2Run:"123-2"}}}},
            {mode:"managed",address:"aws_ecs_express_gateway_service.staging",change:{actions:["create"],after:{service_name:"project2-stage-123-2",cluster:"project2-stage-123-2",tags:{Project2Run:"123-2"}}}}
          ]}'
        else
          plan_owner='123-2'
          [[ "$TEST_CASE" != wrong-owner ]] || plan_owner='999-1'
          jq -n --arg owner "$plan_owner" '{resource_changes:[
            {mode:"managed",address:"aws_ecs_cluster.staging",change:{actions:["delete"],before:{name:"project2-stage-123-2",tags:{Project2Run:$owner}}}},
            {mode:"managed",address:"aws_ecs_express_gateway_service.staging",change:{actions:["delete"],before:{service_name:"project2-stage-123-2",cluster:"arn:aws:ecs:us-east-2:490084508871:cluster/project2-stage-123-2",tags:{Project2Run:$owner}}}}
          ]}'
        fi
        ;;
      *) return 99 ;;
    esac
  }
  return
fi

set -euo pipefail
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export GITHUB_RUN_ID=123 GITHUB_RUN_ATTEMPT=2 GITHUB_REF=refs/heads/main
export TF_VAR_staging_run_owner=123-2
export TF_STATE_BUCKET=project2-tfstate-490084508871-us-east-2
export APPLIED_MARKER
APPLIED_MARKER="$(mktemp)"
export GITHUB_STEP_SUMMARY
GITHUB_STEP_SUMMARY="$(mktemp)"
trap 'rm -f -- "$APPLIED_MARKER" "$GITHUB_STEP_SUMMARY"' EXIT

run_case() {
  TEST_CASE="$1" TF_STATE_KEY="$2" "$BASH" -c 'source "$1" --fixtures; source "$2" "$3"' \
    _ "$script_dir/test-temporary-staging.sh" "$script_dir/temporary-staging.sh" "$3"
}

isolated_key='project2/app/staging-runs/123-2.tfstate'
run_case create "$isolated_key" guard
test ! -s "$APPLIED_MARKER"

for rejected_case in wrong-owner orphan; do
  if run_case "$rejected_case" "$isolated_key" cleanup 2>/dev/null; then
    echo "Cleanup accepted an unsafe $rejected_case plan." >&2
    exit 1
  fi
  test ! -s "$APPLIED_MARKER"
done
if run_case owned project2/staging/terraform.tfstate cleanup; then
  echo 'Cleanup accepted shared staging state.' >&2
  exit 1
fi
test ! -s "$APPLIED_MARKER"

run_case owned "$isolated_key" cleanup
test -s "$APPLIED_MARKER"
echo 'Temporary staging ownership checks passed.'
