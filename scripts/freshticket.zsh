#!/bin/zsh
# @lumina.title Freshservice: Create and Close Ticket
# @lumina.icon 🎫
# @lumina.mode compact
# @lumina.argument1 { "placeholder": "Ticket subject" }

if [[ ( -z ${FS_DOMAIN:-} || -z ${FS_API_KEY:-} ) && -r $HOME/.env_secrets ]]; then
  # Load only the Freshservice settings into this shell, not the file's other exports.
  if ! {
    IFS= read -r -d '' FS_DOMAIN && IFS= read -r -d '' FS_API_KEY
  } < <(
    source "$HOME/.env_secrets" >/dev/null || exit 1
    printf '%s\0%s\0' "${FS_DOMAIN:-}" "${FS_API_KEY:-}"
  ); then
    printf 'Could not load ~/.env_secrets.\n' >&2
    exit 1
  fi
fi
: "${FS_DOMAIN:?Set FS_DOMAIN in ~/.env_secrets}"
: "${FS_API_KEY:?Set FS_API_KEY in ~/.env_secrets}"
typeset +x FS_API_KEY

if ! command -v jq >/dev/null; then
  printf 'freshticket requires jq (brew install jq).\n' >&2
  exit 1
fi

domain="${FS_DOMAIN#https://}"
domain="${domain%/}"
if [[ ! $domain =~ '^[A-Za-z0-9][A-Za-z0-9-]*\.freshservice\.com$' ]]; then
  printf 'FS_DOMAIN must be your Freshservice hostname (e.g. company.freshservice.com).\n' >&2
  exit 1
fi
base="https://${domain}/api/v2"
auth=$(printf '%s:X' "$FS_API_KEY" | base64) || exit 1

request() {
  local step="$1" method="$2" endpoint="$3" payload="$4"
  local response code body
  if ! response=$(curl -q -sS --connect-timeout 10 --max-time 30 -w '\n%{http_code}' \
    -X "$method" -H @- -H 'Content-Type: application/json' \
    --data-binary "$payload" "${base}${endpoint}" <<< "Authorization: Basic ${auth}"); then
    printf '%s failed: no complete response from Freshservice.\n' "$step" >&2
    return 1
  fi
  code="${response##*$'\n'}"
  body="${response%$'\n'*}"
  if [[ $code != 2[0-9][0-9] ]]; then
    printf '%s failed (HTTP %s): %s\n' "$step" "$code" "${body//$'\n'/ }" >&2
    return 1
  fi
  printf '%s' "$body"
}

subject="${1:-Quick Ad-Hoc Support}"
description="${2:-$subject}"
agent_id=54002597251
payload=$(jq -nc --arg subject "$subject" --arg description "$description" \
  --argjson agent "$agent_id" --arg it_category \
  'Request: choose this if you want something new or changed, like a tool, access or equipment' \
  '{subject: $subject, description: ("<p>" + ($description | @html) + "</p>"),
    email: "kelly.crabbe@loopearplugs.com", priority: 1, urgency: 1, impact: 1, status: 2,
    responder_id: $agent, group_id: 54000146570, department_id: 54000476519,
    category: "IT Support", custom_fields: {it_categories: $it_category}}') || exit 1

response=$(request 'Ticket creation' POST /tickets "$payload") || exit 1
if ! ticket_id=$(jq -er '.ticket.id // .id' <<< "$response") || [[ ! $ticket_id =~ '^[0-9]+$' ]]; then
  printf 'Freshservice did not return a valid ticket ID. Check for a created ticket before retrying.\n' >&2
  exit 1
fi

payload=$(jq -nc --arg subject "$subject" --argjson agent "$agent_id" \
  '{time_entry: {time_spent: "00:15", billable: true, agent_id: $agent, note: $subject}}') || exit 1
request "Time entry on #${ticket_id}" POST "/tickets/${ticket_id}/time_entries" "$payload" >/dev/null || exit 1
request "Close of #${ticket_id}" PUT "/tickets/${ticket_id}" '{"status":5}' >/dev/null || exit 1

printf 'Closed #%s: %s (15m)\n' "$ticket_id" "$subject"
