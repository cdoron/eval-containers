#!/bin/bash
# Verifier-side half of terminal-bench-4.1's separate-container grading. Runs as the
# verifier container's command (baked by Dockerfile.verifier), alongside the runner:
#   wait for the runner's `go` -> unpack the declared artifacts at their absolute paths
#   -> run the task's upstream tests/test.sh -> hand /logs/verifier back -> `done`.
# The image's own ENV/WORKDIR/USER apply, as in upstream's separate verifier container.
# IO is a volume shared with the runner (root-only there, so the agent cannot write
# `go` or the artifact tar).
IO=/verifier-io
mkdir -p "$IO/out" /logs/verifier
# One request per `go`: serve repeated grades (the oracle grades after a no-op in one pod).
while true; do
  while [ ! -f "$IO/go" ]; do sleep 1; done
  rm -f "$IO/go"
  # Start each grade clean: a test.sh that times out or dies before writing
  # reward.txt must not inherit the previous request's reward.txt/logs (e.g. the
  # oracle's gold run, then a no-op run in the same pod), which the copy below
  # would hand back as if it were this request's result.
  find /logs/verifier "$IO/out" -mindepth 1 -delete 2>/dev/null || true
  if [ -s "$IO/in.tar" ]; then tar -xpf "$IO/in.tar" --no-same-owner -C / ; fi
  timeout "$(cat "$IO/timeout" 2>/dev/null || echo 600)" bash /tests/test.sh > "$IO/out/test.log" 2>&1
  echo "$?" > "$IO/out/test.rc"
  cp -a /logs/verifier/. "$IO/out/" 2>/dev/null || true
  # cp -a preserves /logs/verifier's permissions, which test.sh (run root-only,
  # per the /tests chmod 700 isolation) can leave root-only/non-world-readable --
  # fine for the protected source, but this copy is the handoff directory the
  # runner's own fetch step reads from outside this container, which doesn't
  # run as that owner. Confirmed live 2026-12-17: reward.txt (and others)
  # landing non-world-readable here caused "tar: ... Permission denied" on
  # fetch for several tasks. Only the copy gets relaxed; /logs/verifier itself
  # is untouched.
  chmod -R a+rX "$IO/out" 2>/dev/null || true
  touch "$IO/done"
done
