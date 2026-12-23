#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 2 ]]; then
  echo "Usage: bash scripts/run-android-ui-tests.sh APK REPORT_DIRECTORY" >&2
  exit 2
fi

apk=$(realpath "$1")
reports=$(realpath -m "$2")
cd "$(dirname "${BASH_SOURCE[0]}")/.."
mkdir -p "$reports"
git rev-parse HEAD > "$reports/SOURCE_COMMIT.txt"
sha256sum "$apk" > "$reports/SHA256SUMS"

serial=$(adb -e get-serialno)
if [[ ! "$serial" =~ ^emulator-[0-9]+$ ]]; then
  echo "Start one disposable Android emulator for this test." >&2
  exit 2
fi
device=(adb -s "$serial")

record_runner_memory() {
  if [[ ${GITHUB_ACTIONS:-} == true ]]; then
    {
      grep -E '^(MemTotal|MemAvailable|SwapFree|SwapTotal):' /proc/meminfo
      grep '^oom_kill ' /proc/vmstat
      if [[ $1 == start ]]; then
        "${device[@]}" shell cat /proc/meminfo |
          grep -E '^(MemTotal|MemAvailable|SwapFree|SwapTotal):' |
          sed 's/^/guest /' || true
      else
        # Record only the failure type, never raw kernel or application logs.
        journalctl -k --no-pager -q 2>/dev/null |
          grep -Ei 'qemu-system|qemu-kvm|emulator64' |
          grep -Eio 'segfault|general protection fault|invalid opcode|killed process' |
          sort | uniq -c || true
      fi
    } > "$reports/memory-$1.txt" || true
  fi
}

today=$(date -u +%F)
lunch_date=$(date -u -d "$today +2 days" +%F)
dinner_date=$(date -u -d "$today +3 days" +%F)
range_start=$lunch_date
range_end=$dinner_date
# The range picker opens on the dinner date's month.
if [[ ${lunch_date:0:7} != "${dinner_date:0:7}" ]]; then
  range_start=$dinner_date
  range_end=$(date -u -d "$dinner_date +1 day" +%F)
fi
date_arguments=(
  -e "LUNCH_DATE_INPUT=$(date -u -d "$lunch_date" +%m/%d/%Y)"
  -e "LUNCH_DATE_LABEL=$(LC_ALL=C date -u -d "$lunch_date" '+%A, %B %-d, %Y')"
  -e "DINNER_DATE_INPUT=$(date -u -d "$dinner_date" +%m/%d/%Y)"
  -e "DINNER_DATE_LABEL=$(LC_ALL=C date -u -d "$dinner_date" '+%A, %B %-d, %Y')"
  -e "RANGE_START_ISO=$range_start"
  -e "RANGE_START_LABEL=$(LC_ALL=C date -u -d "$range_start" '+%A, %B %-d, %Y')"
  -e "RANGE_END_ISO=$range_end"
  -e "RANGE_END_LABEL=$(LC_ALL=C date -u -d "$range_end" '+%A, %B %-d, %Y')"
)

(
  cd backend
  exec python -m uvicorn tests.android_qa:create_app --factory \
    --host 127.0.0.1 --port 8120 --timeout-keep-alive 0
) > "$reports/backend.log" 2>&1 &
backend_pid=$!

cleanup() {
  local status=$?
  record_runner_memory end
  if (( status != 0 )); then
    "${device[@]}" exec-out screencap -p > "$reports/failure.png" || true
    "${device[@]}" reverse --list > "$reports/adb-reverse.txt" || true
    tail -n 50 "$reports/backend.log" >&2
  fi
  "${device[@]}" shell cmd connectivity airplane-mode disable >/dev/null 2>&1 || true
  "${device[@]}" reverse --remove tcp:8120 >/dev/null 2>&1 || true
  kill "$backend_pid" 2>/dev/null || true
  wait "$backend_pid" 2>/dev/null || true
}
trap cleanup EXIT

if [[ ${GITHUB_ACTIONS:-} == true ]]; then
  record_runner_memory start
  {
    "${device[@]}" shell wm size
    "${device[@]}" shell wm density
  } | tee "$reports/display.txt"
fi

wait_for_backend() {
  for ((attempt = 0; attempt < 25; attempt++)); do
    if ! kill -0 "$backend_pid" 2>/dev/null; then
      echo "Android QA backend stopped before it was ready." >&2
      return 1
    fi
    if curl --fail --silent --max-time 2 http://127.0.0.1:8120/health/db >/dev/null; then
      return 0
    fi
    sleep 1
  done
  echo "Android QA backend did not become ready." >&2
  return 1
}

run_flow() {
  local flow=$1
  local output="$reports/$flow"
  mkdir -p "$output"
  maestro --device "$serial" test --format junit --output "$output/report.xml" \
    --debug-output "$output" --test-output-dir "$output" \
    "${date_arguments[@]}" ".maestro/$flow.yaml"
}

wait_for_backend
"${device[@]}" shell cmd connectivity airplane-mode disable
"${device[@]}" reverse tcp:8120 tcp:8120
"${device[@]}" install -r "$apk"
if [[ ${GITHUB_ACTIONS:-} == true ]]; then
  # Let startup and package-install broadcasts finish before launching Maestro.
  timeout 60 "${device[@]}" shell am wait-for-broadcast-idle
fi
run_flow meal-plan-calendar

# ADB forwarding stays active in airplane mode until the runner removes it.
"${device[@]}" reverse --remove tcp:8120
run_flow meal-plan-offline

"${device[@]}" shell cmd connectivity airplane-mode disable
"${device[@]}" reverse tcp:8120 tcp:8120
wait_for_backend
run_flow meal-plan-retry
run_flow meal-plan-range
run_flow meal-plan-save
run_flow meal-plan-onboarding
run_flow meal-plan-eaten
run_flow first-recipe
run_flow pantry-shelves
