#!/bin/sh
# Keep this terminal visible through the rollout and the node drain.
while true; do
  printf '%s ' "$(date +%T)"
  curl -fsS -m 2 http://localhost:8080/api/info | grep -o '"version": *"[^"]*"' || echo FAILED
  sleep 0.5
done
