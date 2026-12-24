PREFIX="${LAB_PREFIX-clab-baseline-}"
PHASE="${PHASE:-before}"
METRICS_DIR="${METRICS_DIR:-metrics}"

if [ -n "${EXEC_CMD:-}" ]; then
  read -r -a EXEC <<<"$EXEC_CMD"
else
  EXEC=(docker)
  if command -v docker >/dev/null 2>&1 && ! docker info >/dev/null 2>&1; then
    EXEC=(sudo docker)
  fi
  EXEC+=(exec)
fi

in_node() {
  local node="$1"
  shift
  "${EXEC[@]}" "${PREFIX}${node}" "$@"
}

reachable() {
  in_node "$1" sh -c "nc -w 3 $2 $3 </dev/null" >/dev/null 2>&1
}

json_escape() {
  printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr '\n' ' '
}

write_metric() {
  mkdir -p "$METRICS_DIR"
  printf '%s\n' "$1" > "${METRICS_DIR}/$2"
  echo "wrote ${METRICS_DIR}/$2"
}
