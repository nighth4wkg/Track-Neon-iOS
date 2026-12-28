#!/bin/bash
# Probe only. Wipes the simulator before every try and ticks one set, with the notification question, the Lock Screen
# card, both or neither. When the simulator hangs, records what its processes are doing.
# Usage: probe-first-rest.sh <place in the order to start at>; needs SIM and a finished build-for-testing.
OUT=/tmp/track-neon-shots
MODES=(both ask card none)
PROCS="SpringBoard backboardd chronod liveactivitiesd usernotificationsd TrackNeon TrackNeonWidgets"
START=$1
shift
mkdir -p "$OUT"
echo "try mode seconds idle_before" > "$OUT/results.txt"

watch_for_hang() { # $1 = name of this try
  while [ ! -f "$OUT/ticked" ]; do sleep 1; done
  sleep 12
  for round in 1 2 3; do
    if [ -f "$OUT/done" ]; then return; fi
    echo "HANG in $1, recording $round"
    top -l 2 -n 15 -s 2 -o cpu | tail -16 > "$OUT/$1-top-$round.txt"
    for p in $PROCS; do
      for id in $(pgrep -x "$p"); do sample "$id" 3 -mayDie -file "$OUT/$1-$p-$round.txt" > /dev/null 2>&1 & done
    done
    sleep 20
  done
}

set -m
n=0
while [ "$SECONDS" -lt 2400 ]; do
  MODE=${MODES[$(((START + n) % 4))]}
  n=$((n + 1))
  NAME="$n-$MODE"
  rm -f "$OUT/ticked" "$OUT/done"
  printf %s "$MODE" > "$OUT/mode"
  xcrun simctl shutdown "$SIM" 2> /dev/null
  xcrun simctl erase "$SIM" || exit 1
  xcrun simctl bootstatus "$SIM" -b > /dev/null
  CALM=0
  for _ in $(seq 20); do
    IDLE=$(top -l 2 -n 0 -s 8 | awk '/CPU usage/ { idle = $7 } END { print int(idle) }')
    if [ "$IDLE" -ge 50 ]; then CALM=$((CALM + 1)); else CALM=0; fi
    if [ "$CALM" -eq 2 ]; then break; fi
  done
  xcrun simctl io "$SIM" recordVideo --codec h264 --force "$OUT/$NAME.mp4" > /dev/null 2>&1 &
  REC=$!
  watch_for_hang "$NAME" &
  WATCH=$!
  xcodebuild test-without-building "$@" > "$OUT/$NAME.log" 2>&1
  kill -- "-$WATCH" 2> /dev/null
  kill -INT "$REC" 2> /dev/null
  wait "$REC" 2> /dev/null
  if [ -f "$OUT/done" ]; then
    TOOK=$(cat "$OUT/done")
  elif [ -f "$OUT/ticked" ]; then
    TOOK=HUNG
  else
    TOOK=never-ticked
  fi
  if ls "$OUT/$NAME"-top-* > /dev/null 2>&1 || [ "$TOOK" = HUNG ]; then
    xcrun simctl spawn "$SIM" log show --last 5m --style compact \
      --predicate 'process IN {"SpringBoard", "chronod", "liveactivitiesd", "usernotificationsd", "TrackNeon", "TrackNeonWidgets"}' \
      2> /dev/null | gzip > "$OUT/$NAME-system.log.gz"
  fi
  echo "$NAME $MODE $TOOK $IDLE" | tee -a "$OUT/results.txt"
done
