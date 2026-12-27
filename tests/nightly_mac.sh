#!/usr/bin/env bash
set -euo pipefail
export GITHUB_SERVER_URL=https://example.org GITHUB_REPOSITORY=test/repo GITHUB_SHA=abc RUNNER_TEMP=${TMPDIR:?}

gh() {
    case "$*" in
        *dispatches*true*) [[ "$scenario" == capacity || "$scenario" == timeout ]] && echo 2 ;;
        *dispatches*) echo 1 ;;
        *runs/1/cancel*) state=cancelled ;;
        *runs/1*--jq\ .status) echo completed ;;
        *runs/1/jobs*)
            if [[ "$state" == queued ]]; then
                echo '{"jobs":[{"id":3,"status":"queued"}]}'
                return
            fi
            echo "{\"jobs\":[{\"id\":3,\"runner_id\":$runner,\"steps\":[],\"status\":\"completed\"}]}" ;;
        *annotations*) echo "The job was not acquired by Runner of type hosted even after multiple attempts" ;;
        *runs/1*) echo "$state" ;;
        *runs/2*) echo success ;;
        "run download $expected "*) return 0 ;;
        *) return 1 ;;
    esac
}
export -f gh
export scenario runner state expected
scenario=hosted runner=1 state=success expected=1
bash tools/nightly_mac.sh
scenario=capacity runner=0 state=cancelled expected=2
bash tools/nightly_mac.sh
scenario=compile runner=1 state=failure
if bash tools/nightly_mac.sh; then exit 1; fi
scenario=timeout runner=0 state=queued expected=2
MAC_QUEUE_SECONDS=0 bash tools/nightly_mac.sh
