#!/usr/bin/env bash
set -euo pipefail

# 单独调度，避免官方任务因容量不足被取消后连带取消发布。
api="repos/$GITHUB_REPOSITORY/actions"
for fallback in false true; do
    id=$(gh api -H 'X-GitHub-Api-Version: 2026-03-10' "$api/workflows/macos-arm.yml/dispatches" \
        -f ref=main -f "inputs[revision]=$GITHUB_SHA" -F "inputs[fallback]=$fallback" --jq .workflow_run_id)
    [[ "$id" =~ ^[0-9]+$ ]]
    echo "$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$id"
    run="$api/runs/$id"
    deadline=$((SECONDS + ${MAC_QUEUE_SECONDS:-600}))
    while true; do
        state=$(gh api "$run" --jq '.conclusion // .status')
        case "$state" in
            success)
                gh run download "$id" -n pvz-macos-arm64 -D "$RUNNER_TEMP"
                exit 0 ;;
            queued|pending|requested|waiting|in_progress)
                if (( SECONDS < deadline )); then sleep 20; continue; fi ;;
            cancelled|failure|timed_out) ;;
            *) exit 1 ;;
        esac
        jobs=$(gh api "$run/jobs")
        if ! jq -e '.jobs | length == 1 and (.[0].runner_id // 0) == 0 and (.[0].steps | length == 0)' <<<"$jobs" >/dev/null; then
            [[ "$state" == in_progress ]] || exit 1
            sleep 20
            continue
        fi
        if jq -e '.jobs[0].status == "queued"' <<<"$jobs" >/dev/null; then
            gh api -X POST "$run/cancel"
            # 取消前若刚好拿到机器，不能把已启动的任务当成容量不足。
            for attempt in {1..12}; do
                [[ $(gh api "$run" --jq .status) == completed ]] && break
                sleep 5
            done
            gh api "$run/jobs" | jq -e '.jobs[0] | .status == "completed" and (.runner_id // 0) == 0 and (.steps | length == 0)' >/dev/null
        else
            job=$(jq -r '.jobs[0].id' <<<"$jobs")
            gh api "repos/$GITHUB_REPOSITORY/check-runs/$job/annotations" \
                --jq '.[].message' | grep -Fi 'not acquired by Runner'
        fi
        break
    done
done
exit 1
