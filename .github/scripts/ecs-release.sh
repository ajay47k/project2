#!/usr/bin/env bash
set -euo pipefail

cluster="$1"
service="${2##*/}"
action="$3"

latest_deployment() {
  aws ecs list-service-deployments --cluster "$cluster" --service "$service" \
    --query 'sort_by(serviceDeployments, &createdAt)[-1]' --output json
}

verify_revision_image() {
  local revision="$1" image="$2"
  if ! aws ecs describe-service-revisions --service-revision-arns "$revision" --output json \
    | jq -e --arg revision "$revision" --arg image "$image" \
        --arg repository "${image%@*}" --arg digest "${image##*@}" '
        any(.serviceRevisions[] | select(.serviceRevisionArn == $revision) | .containerImages[];
          (.image == $repository and .imageDigest == $digest) or
          (.image == $image and (.imageDigest == null or .imageDigest == $digest)))
      ' >/dev/null; then
    printf 'Could not confirm ECS revision %s uses %s\n' "$revision" "$image" >&2
    return 1
  fi
}

wait_for_deployment() {
  local previous_deployment="$1" deployment status deployment_arn attempt
  for ((attempt = 0; attempt < 40; attempt++)); do
    deployment="$(latest_deployment)" || return 1
    status="$(jq -r '.status // ""' <<< "$deployment")" || return 1
    deployment_arn="$(jq -r '.serviceDeploymentArn // ""' <<< "$deployment")" || return 1
    if [[ -n "$deployment_arn" && "$deployment_arn" != "$previous_deployment" ]]; then
      case "$status" in
        ''|PENDING|IN_PROGRESS|ROLLBACK_REQUESTED|ROLLBACK_IN_PROGRESS) ;;
        *)
          printf '%s\n' "$deployment"
          return 0
          ;;
      esac
    fi
    sleep 15
  done
  printf 'Timed out waiting for ECS release: %s/%s (%s)\n' "$cluster" "$service" "$status" >&2
  return 1
}

smoke_test() {
  local url="$1"
  if [[ "$url" != https://* ]]; then
    url="https://$url"
  fi
  curl --fail --silent --show-error --retry 12 --retry-delay 5 \
    --retry-all-errors --max-time 15 "${url%/}/" \
    | grep -F 'Hello from inside a Docker Container!'
}

case "$action" in
  latest)
    latest_deployment | jq -er '.serviceDeploymentArn'
    ;;
  verify|verify-active)
    image="$4"
    url="$5"
    deployment="$(wait_for_deployment "${6:-}")"
    status="$(jq -er '.status' <<< "$deployment")"
    case "$status:$action" in
      SUCCESSFUL:*)
        revision="$(jq -er '.targetServiceRevisionArn' <<< "$deployment")"
        ;;
      ROLLBACK_SUCCESSFUL:verify-active)
        arn="$(jq -er '.serviceDeploymentArn' <<< "$deployment")"
        revision="$(aws ecs describe-service-deployments --service-deployment-arns "$arn" \
          --query 'serviceDeployments[0].rollback.serviceRevisionArn' --output text)"
        ;;
      *)
        printf 'ECS release did not succeed: %s\n' "$status" >&2
        exit 1
        ;;
    esac
    verify_revision_image "$revision" "$image"
    smoke_test "$url"
    printf 'Verified deployment %s (%s)\n' "$(jq -r '.serviceDeploymentArn' <<< "$deployment")" "$image"
    ;;
  verify-rollback)
    previous_deployment="$4"
    stable_image="$5"
    url="$6"
    stable_revision="$(aws ecs describe-service-deployments --service-deployment-arns "$previous_deployment" --output json \
      | jq -er '.serviceDeployments[0] | select(.status == "SUCCESSFUL") | .targetServiceRevision.arn')"
    rejected_deployment=''
    for ((attempt = 0; attempt < 80; attempt++)); do
      deployment="$(latest_deployment)"
      arn="$(jq -er '.serviceDeploymentArn' <<< "$deployment")"
      if [[ "$arn" != "$previous_deployment" ]]; then
        rejected_deployment="$arn"
        status="$(jq -er '.status' <<< "$deployment")"
        case "$status" in
          ROLLBACK_SUCCESSFUL)
            rejected="$(aws ecs describe-service-deployments --service-deployment-arns "$arn" --output json)"
            revision="$(jq -er '.serviceDeployments[0].rollback.serviceRevisionArn' <<< "$rejected")"
            if [[ "$revision" != "$stable_revision" ]]; then
              printf 'ECS restored %s instead of the previous healthy revision %s\n' "$revision" "$stable_revision" >&2
              exit 1
            fi
            verify_revision_image "$revision" "$stable_image"
            smoke_test "$url"
            printf 'Verified rollback of %s to %s (%s)\n' "$arn" "$revision" "$stable_image"
            jq -c '.serviceDeployments[0] | {reason: .rollback.reason, alarms: .alarms.triggeredAlarmNames}' <<< "$rejected"
            exit 0
            ;;
          SUCCESSFUL|STOPPED|ROLLBACK_FAILED)
            printf 'Unexpected staging rehearsal outcome for %s: %s\n' "$arn" "$status" >&2
            exit 1
            ;;
        esac
      fi
      sleep 15
    done
    printf 'Timed out waiting for ECS rollback: %s\n' "$rejected_deployment" >&2
    exit 1
    ;;
  *)
    printf 'Unknown ECS verification action: %s\n' "$action" >&2
    exit 2
    ;;
esac
