#!/usr/bin/env bash
# start-local-vision.sh — start the FastAPI long-lived local vision server.
#
# Usage:
#   ./scripts/start-local-vision.sh                    # uses defaults
#   PORT=8790 ./scripts/start-local-vision.sh          # custom port
#   AUTO_SHUTDOWN=300 ./scripts/start-local-vision.sh  # exit after 5 min idle (dev)
#
# The server loads ViT into RAM (167 MB RSS on M4) and stays resident.
# Once running, Node's localVision provider talks to it via HTTP —
# warm latency 250-350ms vs 6s for cold spawn.
#
# Production runs via launchd (~/Library/LaunchAgents/com.comparetiger.local-vision.plist),
# which auto-starts at boot and restarts on crash. When that job is installed
# this script just restarts it. Do not call this script from ~/.zshrc.

set -euo pipefail
HERE="$(cd "$(dirname "$0")"/.. && pwd)"
cd "$HERE"

# Production runs under launchd (com.comparetiger.local-vision), which sets
# the model dir and detector. If that job is installed, restart it instead
# of starting a second, unconfigured copy: on 1 Dec 2026 a one-off manual
# run of this script grabbed port 8789 without LOCAL_VISION_MODEL_DIR, the
# launchd job then failed to bind, and every photo returned HTTP 500 for 3 days.
LAUNCHD_LABEL="com.comparetiger.local-vision"
if [[ -z "${FORCE_NOHUP:-}" ]] && launchctl print "gui/$(id -u)/$LAUNCHD_LABEL" >/dev/null 2>&1; then
  echo "launchd job $LAUNCHD_LABEL is installed; restarting it (set FORCE_NOHUP=1 for a dev copy)"
  if [[ -f "${PID_FILE:-/tmp/local_vision.pid}" ]]; then
    OLD="$(cat "${PID_FILE:-/tmp/local_vision.pid}" 2>/dev/null || true)"
    [[ -n "$OLD" ]] && kill "$OLD" 2>/dev/null || true
    rm -f "${PID_FILE:-/tmp/local_vision.pid}"
  fi
  launchctl kickstart -k "gui/$(id -u)/$LAUNCHD_LABEL"
  exit 0
fi

# Same model and detector as the launchd plist, so a dev copy behaves like production.
export LOCAL_VISION_MODEL_DIR="${LOCAL_VISION_MODEL_DIR:-$HOME/mahjong-scoreboard/models/mahjong-vision-finetuned-v5}"
export LOCAL_VISION_DETECTOR="${LOCAL_VISION_DETECTOR:-ensemble}"
if [[ ! -d "$LOCAL_VISION_MODEL_DIR" ]]; then
  echo "ERROR: model dir not found: $LOCAL_VISION_MODEL_DIR" >&2
  exit 1
fi

PYTHON_BIN="${PYTHON_BIN:-$HERE/.mlvenv/bin/python}"
PORT="${PORT:-8789}"
HOST="${HOST:-127.0.0.1}"
LOG="${LOG:-/tmp/local_vision.log}"
PID_FILE="${PID_FILE:-/tmp/local_vision.pid}"

# Stop existing
if [[ -f "$PID_FILE" ]]; then
  OLD="$(cat "$PID_FILE" 2>/dev/null || true)"
  if [[ -n "$OLD" ]] && kill -0 "$OLD" 2>/dev/null; then
    echo "stopping existing local_vision pid=$OLD"
    kill "$OLD" || true
    sleep 1
  fi
  rm -f "$PID_FILE"
fi
pkill -f "local_vision_server.py" 2>/dev/null || true
sleep 1

echo "starting local_vision_server on $HOST:$PORT"
nohup "$PYTHON_BIN" scripts/local_vision_server.py --host "$HOST" --port "$PORT" > "$LOG" 2>&1 &
PID=$!
echo "$PID" > "$PID_FILE"

# Wait for /health (max 30s for cold-load)
for i in $(seq 1 30); do
  if curl -s --max-time 1 "http://$HOST:$PORT/health" >/dev/null 2>&1; then
    echo "ready in ${i}s"
    curl -s "http://$HOST:$PORT/health"
    exit 0
  fi
  sleep 1
done

echo "ERROR: server did not become ready within 30s" >&2
echo "--- log tail ---" >&2
tail -30 "$LOG" >&2
exit 1
