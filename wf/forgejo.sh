#!/bin/bash
# Local Forgejo + runner + Mailpit + webhook stub in rootless podman, separate from the agentForge dev instance.
# usage: forgejo.sh up|down|status|gc|reset|repo PROJECT_DIR OWNER/APP|api [--as USER] METHOD PATH [JSON]|git [--as USER] ARGS...
#   repo   prepares a project's repository on this forge, as creating an empty repository does on GitHub: builds the job image, brings up the stack and the accounts when they are missing,
#          makes the empty, unprotected repository OWNER/APP and sets origin of PROJECT_DIR to it. The user then pushes the project's main; install.sh does the rest. It pushes nothing.
# Adapted from agentForge's adapters/forgejo/dev-forge.sh. Names: forge-wf-*, port from host-forgejo.yml (3100).
set -euo pipefail
. "$(dirname "$0")/lib.sh"

FORGEJO_IMAGE=${FORGEJO_IMAGE:-$(cfg get forgejo.image)}
RUNNER_IMAGE=${RUNNER_IMAGE:-$(cfg get forgejo.runner_image)}
JOB_IMAGE=${JOB_IMAGE:-$(cfg get forgejo.job_image)}
MAILPIT_IMAGE=${MAILPIT_IMAGE:-$(cfg get forgejo.mailpit_image)}
MAILPIT_UI=$(cfg get forgejo.mailpit_ui_port)
MAILPIT_SMTP=$(cfg get forgejo.mailpit_smtp_port)
NOTIFY=$(cfg get notify)   # true: Mailpit, the webhook receiver and the instance mailer run (changing it: down, then up)
RECEIVER_PORT=$(cfg get forgejo.receiver_port)
CAPACITY=$(cfg get forgejo.runner_capacity)
NET=forge-wf SRV=forge-wf-forgejo RUN=forge-wf-runner MAIL=forge-wf-mailpit RCV=forge-wf-receiver VOL=forge-wf-data
SOCK=$STATE/podman.sock
ADMIN=wf-admin

podman_service() {
  if curl -fsS --unix-socket "$SOCK" http://d/_ping >/dev/null 2>&1; then return 0; fi
  rm -f "$SOCK"
  nohup podman system service --time=0 "unix://$SOCK" >"$STATE/podman-service.log" 2>&1 &
  echo $! >"$STATE/podman-service.pid"
  wait_for 20 curl -fsS --unix-socket "$SOCK" http://d/_ping || { say "podman service did not start"; exit 1; }
}

start_ctr() { # NAME run-args...: start the container if it exists, else create it
  local name=$1; shift
  if podman container exists "$name"; then podman start "$name" >/dev/null; else podman run -d --name "$name" "$@" >/dev/null; fi
}

start_mailpit() {
  start_ctr "$MAIL" --network "$NET" --network-alias mailpit -p "127.0.0.1:$MAILPIT_UI:8025" -p "127.0.0.1:$MAILPIT_SMTP:1025" "$MAILPIT_IMAGE"
}

start_receiver() {
  mkdir -p "$STATE/receiver"
  start_ctr "$RCV" --network "$NET" --network-alias receiver -p "127.0.0.1:$RECEIVER_PORT:9000" \
    -v "$WF_ROOT/wf/receiver.py:/app/receiver.py:ro" -v "$STATE/receiver:/out" "$JOB_IMAGE" python /app/receiver.py
}

start_forgejo() {
  podman network exists "$NET" || podman network create "$NET" >/dev/null
  podman volume exists "$VOL" || podman volume create "$VOL" >/dev/null
  if podman container exists "$SRV"; then podman start "$SRV" >/dev/null; return; fi
  local mail=(-e FORGEJO__mailer__ENABLED=false)   # notify: the instance mailer sends to Mailpit (set when the container is created)
  [ "$NOTIFY" = true ] && mail=(-e FORGEJO__service__ENABLE_NOTIFY_MAIL=true -e FORGEJO__mailer__ENABLED=true -e FORGEJO__mailer__PROTOCOL=smtp
    -e FORGEJO__mailer__SMTP_ADDR=mailpit -e FORGEJO__mailer__SMTP_PORT=1025 -e "FORGEJO__mailer__FROM=forgejo@$EMAIL_DOMAIN")
  podman run -d --name "$SRV" --network "$NET" --network-alias forgejo -p "127.0.0.1:$PORT:3000" \
    -v "$VOL:/data" \
    -e FORGEJO__database__DB_TYPE=sqlite3 \
    -e FORGEJO__security__INSTALL_LOCK=true \
    -e "FORGEJO__server__ROOT_URL=$BASE/" \
    -e FORGEJO__server__DOMAIN=localhost \
    -e FORGEJO__server__DISABLE_SSH=true \
    -e FORGEJO__service__DISABLE_REGISTRATION=true \
    -e FORGEJO__service__REGISTER_EMAIL_CONFIRM=false \
    -e FORGEJO__actions__ENABLED=true \
    -e FORGEJO__webhook__ALLOWED_HOST_LIST=private \
    "${mail[@]}" "$FORGEJO_IMAGE" >/dev/null
}

# wf-admin: created through the CLI (no account exists yet), token through the API. Credentials stay in files.
ensure_admin() {
  local env=$STATE/$ADMIN.env pw tok
  if [ ! -f "$env" ]; then
    ( umask 077; printf 'WF_USER=%s\nWF_PASSWORD=%s\nWF_TOKEN=\n' "$ADMIN" "$(rand_hex)" >"$env" )
  fi
  . "$env"
  if ! curl -fsS "$BASE/api/v1/users/$ADMIN" >/dev/null 2>&1; then
    podman exec -u git "$SRV" forgejo admin user create --admin --username "$ADMIN" --password "$WF_PASSWORD" \
      --email "$ADMIN@$EMAIL_DOMAIN" --must-change-password=false >/dev/null
  fi
  if [ -z "$WF_TOKEN" ] || [ ! -f "$(hdr "$ADMIN")" ]; then
    curl -sS -o /dev/null -X DELETE -K <(printf 'user = "%s:%s"\n' "$ADMIN" "$WF_PASSWORD") "$BASE/api/v1/users/$ADMIN/tokens/wf" || true
    tok=$(curl -fsS -K <(printf 'user = "%s:%s"\n' "$ADMIN" "$WF_PASSWORD") -X POST -H 'Content-Type: application/json' \
      -d '{"name":"wf","scopes":["all"]}' "$BASE/api/v1/users/$ADMIN/tokens" | jq -r .sha1)
    [ -n "$tok" ] && [ "$tok" != null ] || { say "token creation failed"; exit 1; }
    sed -i "s/^WF_TOKEN=.*/WF_TOKEN=$tok/" "$env"
    ( umask 077; printf 'Authorization: token %s\n' "$tok" >"$(hdr "$ADMIN")" )
  fi
}

runner_up() {
  mkdir -p "$STATE/runner"
  if [ ! -f "$STATE/runner/config.yaml" ]; then
    podman run --rm "$RUNNER_IMAGE" forgejo-runner generate-config >"$STATE/runner/config.yaml"
    # Runner and job containers share the host network, so jobs reach the instance at ROOT_URL (localhost);
    # local images are used as-is.
    sed -i -e 's|^\(\s*network:\).*|\1 "host"|' -e 's|^\(\s*force_pull:\).*|\1 false|' \
      -e "s|^\(\s*capacity:\).*|\1 $CAPACITY|" "$STATE/runner/config.yaml"
  fi
  if [ ! -f "$STATE/runner/.runner" ]; then
    local token
    token=$(podman exec -u git "$SRV" forgejo forgejo-cli actions generate-runner-token | tail -n 1)
    podman run --rm --user 0:0 --network host -v "$STATE/runner:/data" -w /data "$RUNNER_IMAGE" \
      forgejo-runner register --no-interactive --instance "$BASE" --token "$token" \
      --name wf-runner --labels "docker:docker://$JOB_IMAGE" --config config.yaml >/dev/null
  fi
  start_ctr "$RUN" --user 0:0 --network host -v "$STATE/runner:/data" -w /data \
    -v "$SOCK:/var/run/docker.sock" -e DOCKER_HOST=unix:///var/run/docker.sock \
    "$RUNNER_IMAGE" forgejo-runner daemon --config config.yaml
}

cmd=${1:-}
[ $# -gt 0 ] && shift
case "$cmd" in
  up)
    podman image exists "$JOB_IMAGE" || { say "missing $JOB_IMAGE: run 'make image' first"; exit 1; }
    [ "$NOTIFY" != true ] || podman image exists "$MAILPIT_IMAGE" || { say "missing $MAILPIT_IMAGE: pull it once (a download)"; exit 1; }
    podman_service
    podman network exists "$NET" || podman network create "$NET" >/dev/null
    [ "$NOTIFY" != true ] || { start_mailpit; start_receiver; [ -e "$STATE/notify-url" ] || echo "http://localhost:$RECEIVER_PORT/pipeline" >"$STATE/notify-url"
      [ -e "$STATE/notify-mail" ] || jq -nc --arg s "smtp://localhost:$MAILPIT_SMTP" --arg f "wf@$EMAIL_DOMAIN" --arg t "operator@$EMAIL_DOMAIN" '{smtp: $s, from: $f, to: $t}' >"$STATE/notify-mail"; }   # the hook's notifications go to the local receiver and Mailpit until wf/notify.sh sets others
    start_forgejo
    wait_for 90 curl -fsS "$BASE/api/healthz" || { say "forgejo did not become healthy"; exit 1; }
    ensure_admin
    runner_up
    say "forgejo: $BASE$([ "$NOTIFY" != true ] || echo "   mailpit: http://localhost:$MAILPIT_UI (smtp :$MAILPIT_SMTP)   receiver log: $STATE/receiver/receiver.jsonl")"
    ;;
  down)
    podman rm -f "$RUN" "$SRV" "$MAIL" "$RCV" >/dev/null 2>&1 || true
    if [ -f "$STATE/podman-service.pid" ]; then kill "$(cat "$STATE/podman-service.pid")" 2>/dev/null || true; rm -f "$STATE/podman-service.pid" "$SOCK"; fi
    ;;
  reset)
    "$0" down
    podman volume rm -f "$VOL" >/dev/null 2>&1 || true
    podman network rm -f "$NET" >/dev/null 2>&1 || true
    rm -rf "$STATE"
    ;;
  status)
    podman ps -a --filter "name=forge-wf" --format '{{.Names}} {{.Status}}'
    curl -fsS "$BASE/api/healthz" 2>/dev/null || echo "forgejo: not reachable on $BASE"
    ;;
  gc)   # what a cut-short run leaves: CI job containers that never ran, and hook state (strikes, heads, patches, notes) of old tasks
    podman ps -a --filter name=FORGEJO-ACTIONS --filter status=created -q | xargs -r podman rm -f >/dev/null
    find "$STATE/hook" -maxdepth 1 -type f -mtime +30 -delete 2>/dev/null || true
    say "gc done"
    ;;
  repo)
    proj=$(cd "${1:?project directory}" && pwd); app=${2:?OWNER/APP}
    [ -e "$proj/.git" ] || { say "forgejo.sh: $proj is not a git project"; exit 2; }
    command -v podman >/dev/null || { say "forgejo.sh: podman is missing"; exit 2; }
    if ! podman image exists "$JOB_IMAGE"; then say "building the job image $JOB_IMAGE"; podman build -q -t "$JOB_IMAGE" -f "$WF_ROOT/Containerfile.wf-tools" "$WF_ROOT" >/dev/null; fi
    curl -fsS "$BASE/api/healthz" >/dev/null 2>&1 || { say "bringing up the stack"; "$0" up; }
    [ -f "$STATE/operator.env" ] || { say "creating the accounts"; "$WF_ROOT/wf/bootstrap.sh"; }
    ( . "$WF_ROOT/wf/bootstrap.sh"; provision_repo "${app#*/}" app; forge_checkout "$proj" "$app" )
    say "repository $app is ready and empty. Push the project's main: git -C $proj push origin HEAD:main"
    ;;
  api)
    user=$ADMIN
    if [ "${1:-}" = "--as" ]; then user=$2; shift 2; fi
    api "$user" "$@"
    ;;
  git)
    user=$ADMIN
    if [ "${1:-}" = "--as" ]; then user=$2; shift 2; fi
    git_as "$user" "$@"
    ;;
  *)
    say "usage: forgejo.sh up|down|status|gc|reset|api [--as USER] METHOD PATH [JSON]|git [--as USER] ARGS..."
    exit 2
    ;;
esac
