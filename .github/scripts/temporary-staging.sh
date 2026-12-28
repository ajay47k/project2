#!/usr/bin/env bash
set -euo pipefail

if [[ "$GITHUB_REF" != refs/heads/main ]]; then
  echo 'Temporary staging is restricted to main.' >&2
  exit 1
fi

owner="$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT"
[[ "$owner" =~ ^[0-9]+-[0-9]+$ ]]
test "$TF_VAR_staging_run_owner" = "$owner"
test "$TF_STATE_KEY" = "project2/app/staging-runs/$owner.tfstate"
test "$TF_STATE_BUCKET" = 'project2-tfstate-490084508871-us-east-2'
name="project2-stage-$owner"

# Terraform creates both resources with this name and run owner tag.
plan_matches_ownership() {
  local plan="$1" operation="$2"
  terraform show -json "$plan" | jq -e --arg owner "$owner" --arg name "$name" --arg operation "$operation" '
    def owned($record; $address):
      ($record.tags.Project2Run == $owner) and
      (if $address == "aws_ecs_cluster.staging" then $record.name == $name
       elif $address == "aws_ecs_express_gateway_service.staging" then
         $record.service_name == $name and ($record.cluster | split("/") | last) == $name
       else false end);
    [.resource_changes[]? | select(.mode == "managed")] as $changes |
    if $operation == "create" then
      ([$changes[].address] | sort) == ["aws_ecs_cluster.staging", "aws_ecs_express_gateway_service.staging"] and
      all($changes[]; .change.actions == ["create"] and owned(.change.after; .address))
    else
      all($changes[]; .change.actions == ["delete"] and owned(.change.before; .address))
    end
  ' >/dev/null
}

active_cluster() {
  aws ecs describe-clusters --clusters "$name" --include TAGS --output json |
    jq -c '[.clusters[] | select(.status != "INACTIVE")]'
}

case "${1:-}" in
  guard)
    test "$(active_cluster)" = '[]'
    plan_matches_ownership staging.tfplan create
    ;;
  cleanup)
    tracked="$(terraform show -json | jq -c '[.values.root_module.resources[]? | select(.mode == "managed") | .address]')"
    cluster="$(active_cluster)"
    if [[ "$cluster" != '[]' ]]; then
      jq -e --arg name "$name" --arg owner "$owner" '
        length == 1 and .[0].clusterName == $name and
        any(.[0].tags[]?; .key == "Project2Run" and .value == $owner)
      ' <<< "$cluster" >/dev/null
      jq -e 'index("aws_ecs_cluster.staging") != null' <<< "$tracked" >/dev/null

      services="$(aws ecs describe-services --cluster "$name" --services "$name" --include TAGS --output json)"
      if jq -e 'any(.services[]?; .status != "INACTIVE")' <<< "$services" >/dev/null; then
        jq -e --arg name "$name" --arg owner "$owner" '
          [.services[] | select(.status != "INACTIVE")] |
          length == 1 and .[0].serviceName == $name and
          any(.[0].tags[]?; .key == "Project2Run" and .value == $owner)
        ' <<< "$services" >/dev/null
        if ! jq -e 'index("aws_ecs_express_gateway_service.staging") != null' <<< "$tracked" >/dev/null; then
          echo "::error::Run-owned service $name is active without a Terraform state entry. Reconcile it before retrying cleanup."
          exit 1
        fi
      fi
    fi

    terraform plan -destroy -input=false -lock-timeout=5m -out=staging-destroy.tfplan
    plan_matches_ownership staging-destroy.tfplan delete
    terraform apply -input=false -lock-timeout=5m staging-destroy.tfplan
    test "$(active_cluster)" = '[]'
    printf '### Temporary staging cleanup verified\n\nNo active `%s` cluster remains.\n' "$name" >> "$GITHUB_STEP_SUMMARY"
    ;;
  *)
    echo 'Usage: temporary-staging.sh guard|cleanup' >&2
    exit 2
    ;;
esac
