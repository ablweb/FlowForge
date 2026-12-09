#!/bin/bash
# Where the pipeline hook sends its word (the notification): a Discord-shaped webhook and/or an email. Per machine, in the state folder
# (a webhook URL and an SMTP password are secrets: never in a project). No restart: the hook reads them for each message.
# usage: notify.sh show
#        notify.sh discord URL                                  a Discord webhook, or any URL that takes {"username", "content"}
#        notify.sh email TO[,TO...] [--smtp URL] [--from ADDR] [--user USER]    the password: asked for, or WF_SMTP_PASS
#        notify.sh off discord|email|all
#        notify.sh test                                         one message through each channel that is set
# --smtp defaults to the local Mailpit (smtp://localhost:<mailpit_smtp_port>); a real server: smtps://HOST:465 or smtp://HOST:587 (needs --user).
set -euo pipefail
. "$(dirname "$0")/lib.sh"
U=$STATE/notify-url M=$STATE/notify-mail
usage() { sed -n '2,/^set -/p' "$0" | sed -e '$d' -e 's/^# \{0,1\}//' >&2; exit 2; }

case ${1:-show} in
  show)   # the secrets stay hidden: the host of the webhook, the login name
    [ -s "$U" ] && echo "discord: $(sed -E 's#^(https?://[^/]+).*#\1#' "$U")/..." || echo "discord: not set"
    [ -s "$M" ] && jq -r '"email: to \(.to) via \(.smtp | sub("^(?<s>[a-z]+://)([^@/]*@)?"; .s))" + (if .user then " (login \(.user))" else "" end)' "$M" || echo "email: not set";;
  discord)
    [[ ${2:-} == http://* || ${2:-} == https://* ]] || usage
    printf '%s\n' "$2" >"$U"; say "discord: set";;
  email)
    to=${2:-}; [[ $to == *@* ]] || usage; shift 2
    p=$(cfg get forgejo.mailpit_smtp_port 2>/dev/null || true); smtp=${p:+smtp://localhost:$p} from=wf@$EMAIL_DOMAIN user=
    while [ $# -gt 0 ]; do
      case $1 in --smtp) smtp=${2:-}; shift 2;; --from) from=${2:-}; shift 2;; --user) user=${2:-}; shift 2;; *) usage;; esac
    done
    [[ $smtp == smtp://* || $smtp == smtps://* ]] || usage
    pass=${WF_SMTP_PASS:-}
    if [ -n "$user" ] && [ -z "$pass" ]; then
      [ -t 0 ] || { say "no password: run this in a terminal, or set WF_SMTP_PASS"; exit 1; }
      read -rsp "password of $user: " pass; echo >&2
    fi
    WF_PW=$pass jq -nc --arg s "$smtp" --arg f "$from" --arg t "$to" --arg u "$user" \
      '{smtp: $s, from: $f, to: $t} + (if $u != "" then {user: $u, pass: $ENV.WF_PW} else {} end)' >"$M"
    say "email: set";;
  off)
    case ${2:-} in discord) rm -f "$U";; email) rm -f "$M";; all) rm -f "$U" "$M";; *) usage;; esac;;
  test)
    msg="[wf] test: the pipeline's word reaches this channel"
    for ch in webhook mail; do   # (the functions of lib.sh: notify_webhook, notify_mail)
      f=$U; [ $ch = mail ] && f=$M
      [ -s "$f" ] || continue
      rc=0; "notify_$ch" "$msg" >/dev/null 2>&1 || rc=$?
      printf '%s: %s\n' "$([ $ch = mail ] && echo email || echo discord)" "$([ $rc = 0 ] && echo sent || echo "failed (curl exit $rc)")"
    done;;
  *) usage;;
esac
