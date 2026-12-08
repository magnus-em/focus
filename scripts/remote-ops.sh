#!/bin/bash
# remote-ops.sh — Push over-the-air (OTA) tracking rules or pull brother/user diagnostics
# without requiring an app reinstall or notarization wait.
#
# Usage:
#   ./scripts/remote-ops.sh show-config [userId]
#   ./scripts/remote-ops.sh push-config <config.json> [scope]       # scope: global (default) or userId
#   ./scripts/remote-ops.sh add-rule <domain|app|keyword> <pattern> <focus|distraction|ignore> [labelOrCategory] [scope]
#   ./scripts/remote-ops.sh list-diagnostics [limit]
#   ./scripts/remote-ops.sh get-diagnostic <reportId>
#
# Auth: reads FOCUS_ADMIN_KEY from environment or macOS Keychain service `com.magnus.focus.admin`.
set -euo pipefail
cd "$(dirname "$0")/.."

BASE_URL="${FOCUS_SOCIAL_URL:-$(grep -v '^[[:space:]]*#' config/social-url.txt 2>/dev/null | head -n 1 | tr -d '[:space:]' || true)}"
if [ -z "$BASE_URL" ]; then
    echo "error: set FOCUS_SOCIAL_URL or config/social-url.txt" >&2
    exit 1
fi
BASE_URL="${BASE_URL%/}"

admin_key() {
    if [ -n "${FOCUS_ADMIN_KEY:-}" ]; then
        printf '%s' "$FOCUS_ADMIN_KEY"
        return 0
    fi
    local k
    k="$(security find-generic-password -s "com.magnus.focus.admin" -w 2>/dev/null || true)"
    if [ -z "$k" ]; then
        echo "error: set FOCUS_ADMIN_KEY or save it once with: security add-generic-password -U -s com.magnus.focus.admin -a admin -w '<AUTH_SECRET>'" >&2
        exit 1
    fi
    printf '%s' "$k"
}

cmd="${1:-help}"
shift || true

case "$cmd" in
    show-config)
        uid="${1:-}"
        if [ -n "$uid" ]; then
            curl -fsS "$BASE_URL/v1/config?userId=$uid" | python3 -m json.tool
        else
            curl -fsS "$BASE_URL/v1/config" | python3 -m json.tool
        fi
        ;;
    push-config)
        file="${1:?Usage: push-config <file.json> [scope]}"
        scope="${2:-global}"
        key="$(admin_key)"
        curl -fsS -X PUT "$BASE_URL/v1/admin/config?scope=$scope" \
            -H "Content-Type: application/json" \
            -H "X-Focus-Admin-Key: $key" \
            --data-binary "@$file" | python3 -m json.tool
        ;;
    add-rule)
        kind="${1:?Usage: add-rule <domain|app|keyword> <pattern> <focus|distraction|ignore> [labelOrCategory] [scope]}"
        pattern="${2:?missing pattern}"
        action="${3:?missing action}"
        extra="${4:-}"
        scope="${5:-global}"
        key="$(admin_key)"
        current="$(curl -fsS "$BASE_URL/v1/config$( [ "$scope" != "global" ] && echo "?userId=$scope" )")"
        updated="$(python3 - "$current" "$kind" "$pattern" "$action" "$extra" <<'PY'
import json, sys, uuid, datetime
cfg = json.loads(sys.argv[1])
kind, pattern, action, extra = sys.argv[2], sys.argv[3].strip().lower(), sys.argv[4], sys.argv[5]
if action == "focus":
    act = {"focus": {"category": extra if extra else None}}
elif action == "distraction":
    act = {"distraction": {"label": extra if extra else None}}
elif action == "ignore":
    act = {"ignore": {}}
else:
    raise SystemExit(f"unknown action: {action}")
rule = {
    "id": f"remote-{uuid.uuid4().hex[:8]}",
    "matchKind": kind,
    "pattern": pattern,
    "action": act,
    "source": "remote",
    "createdAt": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
}
rules = [r for r in cfg.get("rules", []) if not (r.get("matchKind") == kind and r.get("pattern") == pattern)]
rules.insert(0, rule)
cfg["rules"] = rules
cfg["version"] = int(cfg.get("version", 1)) + 1
print(json.dumps(cfg))
PY
)"
        printf '%s' "$updated" | curl -fsS -X PUT "$BASE_URL/v1/admin/config?scope=$scope" \
            -H "Content-Type: application/json" \
            -H "X-Focus-Admin-Key: $key" \
            --data-binary @- | python3 -m json.tool
        ;;
    list-diagnostics)
        limit="${1:-15}"
        key="$(admin_key)"
        curl -fsS "$BASE_URL/v1/admin/diagnostics?limit=$limit" \
            -H "X-Focus-Admin-Key: $key" | python3 -m json.tool
        ;;
    get-diagnostic)
        id="${1:?Usage: get-diagnostic <reportId>}"
        key="$(admin_key)"
        curl -fsS "$BASE_URL/v1/admin/diagnostics?id=$id" \
            -H "X-Focus-Admin-Key: $key" | python3 -m json.tool
        ;;
    *)
        sed -n '2,12p' "$0"
        ;;
esac
