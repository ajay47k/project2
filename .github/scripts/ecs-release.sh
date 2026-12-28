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
  aws ecs describe-service-revisions --service-revision-arns "$revision" --output json \
    | jq -e --arg image "$image" 'any(.serviceRevisions[].containerImages[]; .image == $image)' >/dev/null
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
    deployment="$(latest_deployment)"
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
    rejected_deployment=''
    for ((attempt = 0; attempt < 80; attempt++)); do
      deployment="$(latest_deployment)"
      arn="$(jq -er '.serviceDeploymentArn' <<< "$deployment")"
      if [[ "$arn" != "$previous_deployment" ]]; then
        rejected_deployment="$arn"
        status="$(jq -er '.status' <<< "$deployment")"
        case "$status" in
          ROLLBACK_SUCCESSFUL)
            revision="$(aws ecs describe-service-deployments --service-deployment-arns "$arn" \
              --query 'serviceDeployments[0].rollback.serviceRevisionArn' --output text)"
            verify_revision_image "$revision" "$stable_image"
            smoke_test "$url"
            printf 'Verified rollback of %s to %s\n' "$arn" "$stable_image"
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
