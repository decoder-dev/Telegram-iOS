#!/bin/bash
# Exact native CI identity; no substitution of one provider's build ID for another.
# This is sourced by the existing native QA scripts, preserving the Codemagic path.
banana_native_identity() {
    local phase="$1" commit="$2"
    if [ "${GITHUB_ACTIONS:-}" = true ]; then
        test "${GITHUB_REPOSITORY:-}" = decoder-dev/Telegram-iOS
        test "${GITHUB_REF:-}" = refs/heads/banana-136-native-qa
        test "${RUNNER_ENVIRONMENT:-}" = github-hosted
        test "${RUNNER_ARCH:-}" = ARM64
        test "$(uname -s)" = Darwin
        test "$(uname -m)" = arm64
        test "${GITHUB_SHA:-}" = "$commit"
        test "${GITHUB_WORKFLOW_REF:-}" = "decoder-dev/Telegram-iOS/.github/workflows/banana136-signature-arm64.yml@refs/heads/banana-136-native-qa"
        [[ "${GITHUB_RUN_ID:-}" =~ ^[0-9]+$ ]]
        [[ "${GITHUB_RUN_ATTEMPT:-}" =~ ^[0-9]+$ ]]
        [[ "$phase" =~ ^[a-z0-9-]+$ ]]
        python3 - "${GITHUB_EVENT_PATH:?}" <<'PY'
import json,sys
event=json.load(open(sys.argv[1]))
assert event["repository"]["full_name"]=="decoder-dev/Telegram-iOS"
assert event["repository"]["private"] is False, "Refuse paid/private runner scope"
PY
        export BANANA_NATIVE_PROVIDER=github
        export BANANA_NATIVE_BUILD_ID="github-${GITHUB_RUN_ID}-${GITHUB_RUN_ATTEMPT}-$phase"
    else
        test -n "${CM_BUILD_ID:-}"
        test "${CM_COMMIT:-}" = "$commit"
        export BANANA_NATIVE_PROVIDER=codemagic
        export BANANA_NATIVE_BUILD_ID="$CM_BUILD_ID"
    fi
}

banana_native_provider_receipt() {
    local out="$1" phase="$2" commit="$3"
    if [ "${BANANA_NATIVE_PROVIDER:-}" = github ]; then
        python3 - "$out/provider-provenance.json" "$phase" "$commit" <<'PY'
import json,os,sys
from pathlib import Path
path,phase,commit=sys.argv[1:]
e=os.environ
value=dict(provider="github", repository=e["GITHUB_REPOSITORY"], ref=e["GITHUB_REF"],
           commit=commit, phase=phase, buildId=e["BANANA_NATIVE_BUILD_ID"],
           runId=e["GITHUB_RUN_ID"], attempt=e["GITHUB_RUN_ATTEMPT"],
           runnerEnvironment=e["RUNNER_ENVIRONMENT"], runnerArchitecture=e["RUNNER_ARCH"],
           workflowRef=e["GITHUB_WORKFLOW_REF"], repositoryPrivate=False)
Path(path).write_text(json.dumps(value,sort_keys=True)+"\n")
PY
    fi
}
