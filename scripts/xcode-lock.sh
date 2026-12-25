# The one-Xcode-job-at-a-time lock of this host. Source it (do not execute it) from a bash
# script running `set -euo pipefail`: it returns once the lock is held, and sets the EXIT,
# TERM, INT and HUP traps that release it, so do not set another EXIT trap afterwards.
LOCK="$HOME/.cloudstack-xcode.lock"
XL_ID="${CWS_WORKFLOW_RUN_ID:-${BUILD_TAG:-run-$$}}"
XL_LIMIT="${CWS_STAGE_TIMEOUT_SECONDS:-2700}"
XL_MARGIN=$((XL_LIMIT / 10)); [ "$XL_MARGIN" -le 300 ] || XL_MARGIN=300
XL_WAIT=$((XL_LIMIT - XL_MARGIN))
xl_field() { sed -n "s/^$1=//p" "$LOCK/holder" 2>/dev/null | head -n1; }
xl_desc() {
  local xl_s
  if [ -f "$LOCK/holder" ]; then
    xl_s=$(xl_field start)
    echo "id=$(xl_field id) pid=$(xl_field pid) start=$xl_s ($(( $(date +%s) - ${xl_s:-0} ))s ago)"
  else
    echo "an Xcode job that recorded no holder"
  fi
}
xl_alive() { local xl_p; xl_p=$(xl_field pid); [ -n "$xl_p" ] && kill -0 "$xl_p" 2>/dev/null; }
xl_old() { [ -n "$(find "$LOCK" -maxdepth 0 -mmin +60 2>/dev/null || true)" ]; }
xl_take() {
  mkdir "$LOCK" 2>/dev/null || return 1
  { echo "id=$XL_ID"; echo "pid=$$"; echo "start=$(date +%s)"; } > "$LOCK/holder.$$" && mv "$LOCK/holder.$$" "$LOCK/holder" || { rmdir "$LOCK" 2>/dev/null; return 1; }
}
xl_reclaim() {
  local xl_m="$LOCK.reclaim"
  find "$xl_m" -maxdepth 0 -mmin +1 -exec rm -rf {} + 2>/dev/null || true
  mkdir "$xl_m" 2>/dev/null || return 1
  if { [ "$1" = dead ] && [ -f "$LOCK/holder" ] && ! xl_alive; } || { [ "$1" = old ] && xl_old; }; then rm -rf "$LOCK"; fi
  rmdir "$xl_m"
  [ ! -e "$LOCK" ]
}
xl_release() { if [ "$(xl_field pid)" = "$$" ]; then rm -rf "$LOCK"; fi; return 0; }
trap xl_release EXIT
trap 'exit 143' TERM
trap 'exit 130' INT
trap 'exit 129' HUP
xl_n=0
until xl_take; do
  if [ -f "$LOCK/holder" ] && ! xl_alive; then
    echo "clearing $LOCK: its holder is gone ($(xl_desc))"
    if xl_reclaim dead; then continue; fi
  elif xl_old; then
    echo "clearing $LOCK: older than 60m ($(xl_desc))"
    if xl_reclaim old; then continue; fi
  fi
  if [ "$xl_n" -ge "$XL_WAIT" ]; then
    echo "timed out after ${XL_WAIT}s waiting for $LOCK, held by $(xl_desc): one Xcode job at a time on this host (docs/EXECUTION_HOSTS.md)"
    exit 1
  fi
  if [ $((xl_n % 60)) -eq 0 ]; then echo "waiting for $LOCK (${xl_n}s of ${XL_WAIT}s), held by $(xl_desc)"; fi
  sleep 1
  xl_n=$((xl_n+1))
done
# end xcode lock
