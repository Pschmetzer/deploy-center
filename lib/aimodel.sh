# shellcheck shell=bash
# lib/aimodel.sh — which Claude model answers a question of `deploys ai`, the monthly token cap and what was used.
# AI_MODELS names the models this version knows. A newer one works too: any id that starts with "claude-"; whether your key
# may use it is what `deploys ai verify` asks. Sourced by deploys; uses CONFIG_DIR, AI_MODELS, AI_DEFAULT_MODEL,
# AI_SHIP_MODEL, AI_DEFAULT_CAP, AI_USAGE, file_lock, file_unlock.

ai_model_ok() { case " $AI_MODELS " in *" ${1:-} "*) [ -n "${1:-}" ]; return ;; esac; [[ "${1:-}" =~ ^claude-[a-z0-9-]{3,60}$ ]]; }
# ai_model_note <id>: one line when this version does not know the model.
ai_model_note() { case " $AI_MODELS " in *" $1 "*) ;; *) echo "Note: this version does not know $1. Ask whether your key may use it: deploys ai verify" >&2 ;; esac; }
ai_model() { local m; m="$(cat "$CONFIG_DIR/ai-model" 2>/dev/null || true)"; echo "${m:-$AI_DEFAULT_MODEL}"; }
# The model for one question: its own choice (`deploys ai model <question> <id>`), else the one model chosen for
# everything, else the built-in split: the small model explains, the large one judges "is this safe to ship?".
AI_QUESTIONS="explain notes ship ask slow"
ai_model_for() {  # ai_model_for <question>
  local m="" q="${1:-}"
  case " $AI_QUESTIONS " in *" $q "*) m="$(cat "$CONFIG_DIR/ai-model-$q" 2>/dev/null || true)";; esac
  if ai_model_ok "$m"; then echo "$m"; return; fi
  m="$(cat "$CONFIG_DIR/ai-model" 2>/dev/null || true)"
  if ai_model_ok "$m"; then echo "$m"; return; fi
  [ "$q" = ship ] && echo "$AI_SHIP_MODEL" || echo "$AI_DEFAULT_MODEL"
}
ai_cap() { local c; c="$(cat "$CONFIG_DIR/ai-cap" 2>/dev/null || true)"; case "$c" in ''|*[!0-9]*) echo "$AI_DEFAULT_CAP";; *) echo "$c";; esac; }
ai_month() { date -u +%Y-%m; }
ai_used() { local u; u="$(jq -r --arg m "$(ai_month)" '.[$m] // 0' "$AI_USAGE" 2>/dev/null || true)"; echo "${u:-0}"; }
ai_add_usage() {  # ai_add_usage <tokens>
  local t l=""; t="$(mktemp "$CONFIG_DIR/.ai-usage.XXXXXX")"
  # Two runs at once would both read the old count, and one would be lost.
  file_lock "$AI_USAGE" && l=1
  # A file that is no JSON object (cut off by a crash) starts again at {}: otherwise nothing was ever counted and the cap never held.
  { jq -e 'type == "object"' "$AI_USAGE" >/dev/null 2>&1 && cat "$AI_USAGE" || echo '{}'; } \
    | jq --arg m "$(ai_month)" --argjson n "$1" '.[$m] = ((.[$m] // 0) + $n)' > "$t" && mv "$t" "$AI_USAGE" || rm -f "$t"
  [ -z "$l" ] || file_unlock "$AI_USAGE"
}
