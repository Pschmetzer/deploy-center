# shellcheck shell=bash
# Sourced by the providers that can switch auto-deploy on again; uses die and jq.

# on_many <provider> <Label> <one-function> <what this tool switched off, one per line> <args…>:
# `autodeploy-on <name>|--all [--dry-run] [--json]` for a provider that remembers what it switched off.
# --all restores only that, one by one; a failure does not stop the rest.
on_many() {
  local p="$1" label="$2" one="$3" mine="$4" a t="" dry="" j="" todo id bad=0 failed=""; shift 4
  # --dry-run=… counts as a dry run (as the guard in deploys reads it); any other option is a mistake, never a name.
  for a in "$@"; do case "$a" in --dry-run|--dry-run=*) dry=1 ;; --json) j=1 ;; --all) t="$a" ;; -*) die "Unknown option $a" ;; *) t="$a" ;; esac; done
  [ "${json:-0}" != 1 ] || j=1
  [ -n "$t" ] || die "Give a name or --all"
  todo="$t"; [ "$t" != --all ] || todo="$mine"
  if [ -n "$dry" ]; then
    if [ -n "$j" ]; then
      printf '%s\n' "$todo" | jq -R -s -c --arg p "$p" '[split("\n")[] | select(length > 0) | {name:., id:., action:"on", reason:null}]
        | {provider:$p, dryRun:true, items:., on:length, skipped:0}'
    else
      while IFS= read -r id; do [ -z "$id" ] || echo "$label: would turn on $id (pushes build again)"; done <<< "$todo"
      echo "Dry run: nothing changed."
    fi
    return 0
  fi
  if [ "$t" != --all ]; then "$one" "$t"; return; fi
  [ -n "$todo" ] || { echo "$label: this tool has switched nothing off, so there is nothing to switch on."; return 0; }
  while IFS= read -r id; do
    [ -n "$id" ] || continue; ( "$one" "$id" ) || { bad=$((bad + 1)); failed="$failed${failed:+, }$id"; }
  done <<< "$todo"
  [ "$bad" = 0 ] || die "$bad could not be switched on ($failed; see above); the others are done"
}
