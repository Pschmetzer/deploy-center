# shellcheck shell=bash
# lib/x-checkpoint.sh — `deploys checkpoint`: the state of a working folder before each order, kept in a private git ref.
#
#   deploys checkpoint on | off | status
#   deploys checkpoint save [<folder>] [--label "text"]
#   deploys checkpoint list [<folder>] [--json]
#   deploys checkpoint diff <id> [<folder>]            what the order after checkpoint <id> changed
#   deploys checkpoint restore <id> --to <new-folder> [<folder>]
#   deploys checkpoint hook                            the UserPromptSubmit hook (reads the hook JSON on stdin)
#
# Untracked secret files (see ckp_add) are left out and named.
# Opt-in: `checkpoint on` sets the flag, then the hook saves; without the flag the hook does nothing. A checkpoint is a commit
# of the working tree (tracked and new files, not ignored ones) under refs/deploys/checkpoints/, made with a temporary index:
# the real index, the branch and the files are never touched. Nothing is saved twice when nothing changed. The newest 50 are
# kept. Restoring writes the files into a NEW, empty folder only; it never overwrites the working folder.
# Sourced by deploys; uses CONFIG_DIR, die, die_usage, json (--json).
# x-command: checkpoint | save the working folder before each order in a private git ref; see what an order changed; restore into a new folder | deploys checkpoint on|off|status | save|list|diff|restore|hook

CHECKPOINT_KEEP=50
CHECKPOINT_REF=refs/deploys/checkpoints

# ckp_base <top>: the ref prefix of ONE working folder (linked worktrees share refs/, so each gets its own namespace)
ckp_base() { echo "$CHECKPOINT_REF/$(printf %s "$1" | cksum | cut -d" " -f1)"; }

ckp_flag() { echo "$CONFIG_DIR/checkpoint.on"; }
ckp_top() {  # ckp_top <folder>: the git top level of the folder, or nothing
  git -C "${1:-.}" rev-parse --show-toplevel 2>/dev/null
}

# ckp_add <top> <index>: `git add -A .` into the temporary index, without secret files that git does not track and
# .gitignore does not cover (.env*, *.pem, *.key; not the templates .env.example, .sample, .template). They are
# named on stderr: a checkpoint must not put them into the git objects.
ckp_add() {
  local top="$1" idx="$2" p ex=() names=""
  while IFS= read -r -d '' p; do
    case "${p##*/}" in
      .env*.example|.env*.sample|.env*.template) ;;
      .env*|*.pem|*.key) ex+=(":(exclude,literal)$p"); names="$names${names:+, }$p" ;;
    esac
  done < <(git -C "$top" ls-files --others --exclude-standard -z 2>/dev/null)
  GIT_INDEX_FILE="$idx" git -C "$top" add -A -- . ${ex[@]+"${ex[@]}"} >/dev/null 2>&1 || return 1
  [ -z "$names" ] || printf 'Left out of the checkpoint (secret files that .gitignore does not cover): %s\n' "$(printf %s "$names" | tr -d '[:cntrl:]')" >&2
}

# ckp_save <folder> <label>: prints the new id, or "unchanged"; nothing in the real index or on the branch changes.
ckp_save() {  # a wrapper so the temporary index is always removed
  local rc=0 idx; idx="$(mktemp "${TMPDIR:-/tmp}/deploys-ckp.XXXXXX")" || return 1; rm -f "$idx"
  CKP_IDX="$idx" ckp_save_run "$@" || rc=$?
  rm -f "$idx"; return "$rc"
}
ckp_save_run() {
  local top="$1" label="${2:-}" idx="$CKP_IDX" tree parent last ts n id commit
  if parent="$(git -C "$top" rev-parse -q --verify HEAD 2>/dev/null)"; then GIT_INDEX_FILE="$idx" git -C "$top" read-tree "$parent" 2>/dev/null || return 1; fi
  ckp_add "$top" "$idx" || return 1
  tree="$(GIT_INDEX_FILE="$idx" git -C "$top" write-tree 2>/dev/null)" || return 1
  last="$(git -C "$top" for-each-ref --sort=-refname --count=1 --format='%(objectname)' "$(ckp_base "$top")/" 2>/dev/null)"
  if [ -n "$last" ] && [ "$(git -C "$top" rev-parse "$last^{tree}" 2>/dev/null)" = "$tree" ]; then echo unchanged; return 0; fi
  ts="$(date +%Y%m%dT%H%M%S)"
  n=0
  # No parent: a parent link would keep every pruned checkpoint reachable from the newest one.
  commit="$(printf 'checkpoint %s\n' "${label:-before an order}" |
    GIT_AUTHOR_NAME=deploys GIT_AUTHOR_EMAIL=deploys@localhost GIT_COMMITTER_NAME=deploys GIT_COMMITTER_EMAIL=deploys@localhost \
    git -C "$top" commit-tree "$tree" 2>/dev/null)" || return 1
  # The counter is padded so ids sort in ref-name order; the ref is created only while absent (all-zero old value), else the next number.
  while [ "$n" -lt 10000 ]; do
    id="$ts-$(printf '%04d' "$n")"
    if git -C "$top" update-ref "$(ckp_base "$top")/$id" "$commit" 0000000000000000000000000000000000000000 2>/dev/null; then break; fi
    n=$((n + 1))
  done
  [ "$n" -lt 10000 ] || return 1
  # keep the newest $CHECKPOINT_KEEP
  git -C "$top" for-each-ref --sort=-refname --format='%(refname)' "$(ckp_base "$top")/" 2>/dev/null |
    tail -n +$((CHECKPOINT_KEEP + 1)) | while read -r r; do git -C "$top" update-ref -d "$r"; done
  echo "$id"
}

ckp_ids() { git -C "$1" for-each-ref --sort=refname --format='%(refname:strip=4)' "$(ckp_base "$1")/" 2>/dev/null; }

x_checkpoint_main() {
  local sub="${1:-status}" f top id dir to label="" next in prompt cwd said
  f="$(ckp_flag)"
  [ "$#" -eq 0 ] || shift
  case "$sub" in
    -h|--help) echo 'Usage: deploys checkpoint on|off|status | save [<folder>] [--label text] | list [<folder>] [--json] | diff <id> [<folder>] | restore <id> --to <new-folder> [<folder>]'; return 0 ;;
    on) mkdir -p "$CONFIG_DIR" && : > "$f" || die "Could not write $f"
      echo "Checkpoints are on. The hook command for a UserPromptSubmit hook: deploys checkpoint hook"; return 0 ;;
    off) rm -f "$f"; echo "Checkpoints are off (the saved ones stay)."; return 0 ;;
    status) if [ -e "$f" ]; then echo "Checkpoints are on."; else echo "Checkpoints are off (deploys checkpoint on)."; fi; return 0 ;;
    hook)  # never blocks the prompt: every failure is silent, the exit code is 0
      [ -e "$f" ] || return 0
      in="$(cat 2>/dev/null || true)"
      cwd="$(jq -r '.cwd // empty' <<<"$in" 2>/dev/null)" || cwd=""
      prompt="$(jq -r '.prompt // empty' <<<"$in" 2>/dev/null | head -n 1 | cut -c1-80 | tr -d '[:cntrl:]')" || prompt=""
      [ -n "$cwd" ] && [ -d "$cwd" ] || return 0
      top="$(ckp_top "$cwd")" || return 0
      [ -n "$top" ] || return 0
      # Left-out secret files are said to the person (systemMessage is shown, not given to the model).
      said="$(ckp_save "$top" "$prompt" 2>&1)" || said=""
      case "$said" in *unchanged*) ;; *"Left out"*) jq -nc --arg m "$(grep '^Left out' <<<"$said")" '{systemMessage: $m}' 2>/dev/null || true ;; esac
      return 0 ;;
    save|list|diff|restore) ;;
    *) die_usage "Usage: deploys checkpoint on|off|status | save | list | diff <id> | restore <id> --to <new-folder>" ;;
  esac
  local args=() a
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --label) label="${2:-}"; shift ;;
      --to) to="${2:-}"; shift ;;
      --json) json=1 ;;
      -*) die_usage "Unknown option $1" ;;
      *) a="$1"; args+=("$a") ;;
    esac
    shift
  done
  case "$sub" in
    save|list) id=""; dir="${args[0]:-.}" ;;
    diff|restore) id="${args[0]:-}"; dir="${args[1]:-.}"; [ -n "$id" ] || die_usage "Usage: deploys checkpoint $sub <id> ... (ids: deploys checkpoint list)" ;;
  esac
  top="$(ckp_top "$dir" || true)"; [ -n "$top" ] || die "$dir is not in a git folder"
  case "$sub" in
    save) id="$(ckp_save "$top" "$label")" || die "Could not save a checkpoint"
      if [ "$id" = unchanged ]; then echo "Nothing changed since the last checkpoint."; else echo "Saved checkpoint $id."; fi ;;
    list)
      if [ "${json:-0}" = 1 ]; then
        ckp_ids "$top" | while read -r i; do
          [ -n "$i" ] || continue
          jq -nc --arg id "$i" --arg s "$(git -C "$top" log -1 --format=%s "$(ckp_base "$top")/$i" 2>/dev/null)" '{id: $id, label: ($s | sub("^checkpoint "; ""))}'
        done | jq -sc .
      else
        [ -n "$(ckp_ids "$top")" ] || { echo "No checkpoints yet (deploys checkpoint on, or deploys checkpoint save)."; return 0; }
        ckp_ids "$top" | while read -r i; do printf '  %s  %s\n' "$i" "$(git -C "$top" log -1 --format=%s "$(ckp_base "$top")/$i" 2>/dev/null | sed 's/^checkpoint //')"; done
      fi ;;
    diff|restore)
      [[ "$id" =~ ^[0-9]{8}T[0-9]{6}-[0-9]{4}$ ]] && git -C "$top" rev-parse -q --verify "$(ckp_base "$top")/$id" >/dev/null 2>&1 || die "No such checkpoint: $id (deploys checkpoint list)"
      if [ "$sub" = diff ]; then
        next="$(ckp_ids "$top" | awk -v i="$id" '$0 > i {print; exit}')"
        if [ -n "$next" ]; then git -C "$top" diff --stat -p "$(ckp_base "$top")/$id" "$(ckp_base "$top")/$next" --
        else
          # the last checkpoint: against the working folder as it is now, through a temporary index; a failure is reported, not read as "no changes"
          local idx cur rc=0; idx="$(mktemp "${TMPDIR:-/tmp}/deploys-ckp.XXXXXX")"; rm -f "$idx"
          if GIT_INDEX_FILE="$idx" git -C "$top" read-tree "$(ckp_base "$top")/$id" && ckp_add "$top" "$idx" &&
             cur="$(GIT_INDEX_FILE="$idx" git -C "$top" write-tree)"; then
            git -C "$top" diff --stat -p "$(ckp_base "$top")/$id" "$cur" -- || rc=$?
          else rc=1; fi
          rm -f "$idx"
          [ "$rc" = 0 ] || die "Could not compare the checkpoint with the working folder"
        fi
        return 0
      fi
      [ -n "${to:-}" ] || die_usage "Usage: deploys checkpoint restore <id> --to <new-folder> (it never writes into the working folder)"
      if [ -e "$to" ] && { [ ! -d "$to" ] || [ -n "$(ls -A "$to" 2>/dev/null)" ]; }; then die "$to exists and is not empty; restore goes into a new folder only"; fi
      mkdir -p "$to" || die "Could not create $to"
      # Never inside the working tree, and the folder is taken while it is empty: rmdir at the end fails for a writer that got there first.
      local absto abstop ridx; absto="$(cd "$to" && pwd -P)"; abstop="$(cd "$top" && pwd -P)"
      case "$absto/" in "$abstop"/*) rmdir "$to" 2>/dev/null; die "$to is inside $top; restore goes outside the working folder" ;; esac
      # checkout-index writes the saved tree as it is; git archive would drop export-ignore files and expand export-subst.
      ridx="$(mktemp "${TMPDIR:-/tmp}/deploys-ckp.XXXXXX")"; rm -f "$ridx"
      if ! { GIT_INDEX_FILE="$ridx" git -C "$top" read-tree "$(ckp_base "$top")/$id" && GIT_INDEX_FILE="$ridx" git -C "$top" checkout-index -a -f --prefix="$absto/"; }; then
        rm -f "$ridx"; die "Could not write the files into $to"
      fi
      rm -f "$ridx"
      echo "Checkpoint $id is in $to. Nothing in $top was changed." ;;
  esac
}
