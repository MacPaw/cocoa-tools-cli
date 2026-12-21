#!/usr/bin/env bash

set -Eeo pipefail

# Fails unless the workflow run that triggered this one succeeded for the expected event, and
# its head commit comes from the expected repository.
#
# The workflow_run branch filter matches the head branch name only, so a fork pull request
# from a branch named main passes it. The event and repository checks stop that run before
# any job checks out the fork's commit with this repository's secrets.
#
# This has to fail rather than skip: a run whose jobs all skip is reported as successful,
# which would advertise a green Build to the Release workflow even though the upstream
# workflow was red.

: "${UPSTREAM_WORKFLOW:?UPSTREAM_WORKFLOW is required}"
: "${UPSTREAM_CONCLUSION:?UPSTREAM_CONCLUSION is required}"
: "${UPSTREAM_REQUIRED_EVENT:?UPSTREAM_REQUIRED_EVENT is required}"
: "${UPSTREAM_REQUIRED_HEAD_REPOSITORY:?UPSTREAM_REQUIRED_HEAD_REPOSITORY is required}"

UPSTREAM_EVENT="${UPSTREAM_EVENT:-""}"
UPSTREAM_HEAD_REPOSITORY="${UPSTREAM_HEAD_REPOSITORY:-""}"

die() {
  echo "::error::${*}"
  exit 1
}

if [[ ${UPSTREAM_CONCLUSION} != "success" ]]; then
  die "${UPSTREAM_WORKFLOW} concluded as ${UPSTREAM_CONCLUSION}; not building."
fi

if [[ ${UPSTREAM_EVENT} != "${UPSTREAM_REQUIRED_EVENT}" ]]; then
  die "${UPSTREAM_WORKFLOW} ran for ${UPSTREAM_EVENT:-"an unknown event"}, not ${UPSTREAM_REQUIRED_EVENT}; not building."
fi

if [[ ${UPSTREAM_HEAD_REPOSITORY} != "${UPSTREAM_REQUIRED_HEAD_REPOSITORY}" ]]; then
  die "${UPSTREAM_WORKFLOW} ran for a commit from ${UPSTREAM_HEAD_REPOSITORY:-"an unknown repository"}, not ${UPSTREAM_REQUIRED_HEAD_REPOSITORY}; not building."
fi

echo "${UPSTREAM_WORKFLOW} succeeded for ${UPSTREAM_EVENT} in ${UPSTREAM_HEAD_REPOSITORY}"
