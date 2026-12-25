#!/bin/bash
# Tests for integrations/emacs: Emacs in batch mode (ERT) against a stand-in `deploys` that answers from fixtures and
# logs its arguments. No network, no real projects. Skipped (exit 0, says so) when emacs is not installed.
. "$(dirname "${BASH_SOURCE[0]}")/../../tests/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
if ! command -v emacs >/dev/null 2>&1; then echo "skip emacs: emacs is not installed"; exit 0; fi
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/deploys" <<'SH'
#!/bin/bash
echo "$*" >> "$FAKE_LOG"
case "$*" in
  "status --json --no-github")
    [ -n "${FAKE_BROKEN:-}" ] && { echo "Error: no key" >&2; exit 1; }
    echo '[{"platform":"vercel","name":"site","building":false,"state":"READY"},
           {"platform":"render","name":"api","building":false,"state":"build_failed"},
           {"platform":"vercel","name":"app-web","building":false,"state":"READY"},
           {"platform":"vercel","name":"docs-web","building":true,"state":"BUILDING"},
           {"platform":"netlify","name":"site","building":false,"state":"ready"}]' ;;
  "changed --json")
    [ -n "${FAKE_NO_CHANGED:-}" ] && exit 1
    [ -n "${FAKE_NOTHING:-}" ] && { echo '[]'; exit 0; }
    echo '[{"platform":"vercel","name":"app-web","pendingCommits":4},{"platform":"render","name":"api","pendingCommits":1}]' ;;
  "why app-web") echo "app-web: 4 commits wait. Nothing holds it back: deploys deploy app-web" ;;
  "logs api") echo "Build failed: missing module" ;;
  "is-live abc1234") echo "abc1234: live on app-web since 10:02" ;;
  "vercel deploy app-web") echo "Started app-web" ;;
  *) echo "unexpected: $*" >&2; exit 2 ;;
esac
SH
chmod +x "$tmp/deploys"
cat > "$tmp/test.el" <<'EL'
(require 'ert)
(require 'deploy-center)
(defun dc-log () (if (file-exists-p (getenv "FAKE_LOG")) (with-temp-buffer (insert-file-contents (getenv "FAKE_LOG")) (buffer-string)) ""))
(defun dc-clear () (with-temp-file (getenv "FAKE_LOG")))
(defun dc-wait (pred) (let ((n 0)) (while (and (not (funcall pred)) (< n 250)) (accept-process-output nil 0.02) (setq n (1+ n))) (funcall pred)))
(defun dc-read () (deploy-center--reset) (let (done) (deploy-center-refresh (lambda (ok) (setq done (list ok)))) (dc-wait (lambda () done)) (car done)))
(defun dc-buf (name) (and (get-buffer name) (with-current-buffer name (buffer-string))))
(setq deploy-center-cli (getenv "FAKE_CLI") deploy-center-lang "en")

(ert-deftest dc-statusline-and-reads ()
  (dc-clear)
  (should (dc-read))
  (should (equal (deploy-center-mode-line) "✗1 ⚙1 ⏳1"))
  (should (equal (dc-log) "status --json --no-github\nchanged --json\n")))

(ert-deftest dc-order-and-two-hosts ()
  (dc-read)
  (should (equal (mapcar (lambda (r) (plist-get r :kind)) deploy-center--projects) '(failed building waiting live live)))
  (should (equal (plist-get (nth 2 deploy-center--projects) :commits) 4))
  (should (member "netlify:site" (mapcar (lambda (r) (plist-get r :ref)) deploy-center--projects)))
  (should (member "vercel:site" (mapcar (lambda (r) (plist-get r :ref)) deploy-center--projects))))

(ert-deftest dc-list-buffer ()
  (deploy-center--reset) (dc-clear)
  (deploy-center)
  (dc-wait (lambda () (and (not deploy-center--loading) deploy-center--projects)))
  (with-current-buffer "*Deploy Center*"
    (should (eq major-mode 'deploy-center-list-mode))
    (goto-char (point-min))
    (should (equal (tabulated-list-get-id) "api"))
    (should (string-match-p "4 commits waiting" (buffer-string)))
    (should (string-match-p "✗1 ⚙1 ⏳1" (format "%s" header-line-format)))))

(ert-deftest dc-why-log-is-live ()
  (dc-read) (dc-clear)
  (deploy-center-why "app-web")
  (should (dc-wait (lambda () (let ((s (dc-buf "*deploys why*"))) (and s (string-match-p "Nothing holds it back" s))))))
  (deploy-center-log "api")
  (should (dc-wait (lambda () (let ((s (dc-buf "*deploys log*"))) (and s (string-match-p "missing module" s))))))
  (deploy-center-is-live "abc1234")
  (should (dc-wait (lambda () (let ((s (dc-buf "*deploys is-live*"))) (and s (string-match-p "live on app-web" s))))))
  (should (equal (dc-log) "why app-web\nlogs api\nis-live abc1234\n"))
  (dc-clear)
  (deploy-center-is-live "nothex!")
  (should (equal (dc-log) "")))

(ert-deftest dc-deploy-asks-first ()
  (dc-read) (dc-clear)
  (let (asked)
    (cl-letf (((symbol-function 'yes-or-no-p) (lambda (q) (setq asked q) nil)))
      (deploy-center-deploy "app-web")
      (should (dc-wait (lambda () asked))))
    (should (string-match-p "app-web (vercel)" asked))
    ;; The list is read again before the question, never taken from the last read.
    (should (equal (dc-log) "status --json --no-github\nchanged --json\n"))
    (dc-clear)
    (cl-letf (((symbol-function 'yes-or-no-p) (lambda (_) t)))
      (deploy-center-deploy "app-web")
      (should (dc-wait (lambda () (and (string-match-p "deploy app-web\nstatus --json --no-github\nchanged --json" (dc-log))
                                       (not deploy-center--loading))))))
    (should (equal (dc-log) "status --json --no-github\nchanged --json\nvercel deploy app-web\nstatus --json --no-github\nchanged --json\n"))))

(ert-deftest dc-unknown-project ()
  (dc-read) (dc-clear)
  (let (msg)
    (cl-letf (((symbol-function 'message) (lambda (f &rest a) (setq msg (apply #'format f a)))))
      (deploy-center-deploy "nope")
      (dc-wait (lambda () (and msg (string-match-p "nope" msg)))))
    (should (string-match-p "No project named nope" msg))
    (should-not (string-match-p "deploy nope" (dc-log)))))

(ert-deftest dc-german ()
  (dc-read) (dc-clear)
  (let ((deploy-center-lang "de") asked)
    (cl-letf (((symbol-function 'yes-or-no-p) (lambda (q) (setq asked q) nil)))
      (deploy-center-deploy "app-web")
      (should (dc-wait (lambda () asked))))
    (should (string-match-p "jetzt in Produktion deployen" asked))))

(ert-deftest dc-nothing-waiting-was-read ()
  (setenv "FAKE_NOTHING" "1")
  (should (dc-read))
  (should (plist-get (car (last deploy-center--projects)) :known))
  (setenv "FAKE_NOTHING" nil))

(ert-deftest dc-failures ()
  (setenv "FAKE_BROKEN" "1")
  (should-not (dc-read))
  (should (string-match-p "could not read" deploy-center--error))
  (setenv "FAKE_BROKEN" nil)
  (setenv "FAKE_NO_CHANGED" "1")
  (should (dc-read))
  (should (equal (deploy-center-mode-line) "✗1 ⚙1"))
  (should-not (plist-get (car (last deploy-center--projects)) :known))
  (setenv "FAKE_NO_CHANGED" nil)
  (let ((deploy-center-cli "/nonexistent/deploys") (process-environment (cons "DEPLOYS" process-environment)) (exec-path '("/nonexistent")) msg)
    (cl-letf (((symbol-function 'message) (lambda (f &rest a) (setq msg (apply #'format f a)))))
      (deploy-center))
    (should (string-match-p "CLI was not found" msg))))

(ert-deftest dc-mode-line-mode ()
  (deploy-center-mode-line-mode 1)
  (should (member deploy-center--mode-line-entry global-mode-string))
  (deploy-center-mode-line-mode -1)
  (should-not (member deploy-center--mode-line-entry global-mode-string)))
EL
FAKE_LOG="$tmp/log" FAKE_CLI="$tmp/deploys" emacs --batch -Q -L emacs -l "$tmp/test.el" -f ert-run-tests-batch-and-exit > "$tmp/out" 2>&1
rc=$?
grep -E '^ *(passed|FAILED) ' "$tmp/out" | sed -E 's/^ *passed +[0-9]+\/[0-9]+ +/ok   /; s/^ *FAILED +[0-9]+\/[0-9]+ +/FAIL /; s/ \([0-9.]+ sec\)$//'
[ "$rc" = 0 ] || grep -B2 -A12 'FAILED\|Test .* condition' "$tmp/out" | head -40
# The package byte-compiles without a warning.
if emacs --batch -Q -L emacs --eval '(progn (setq byte-compile-error-on-warn t) (setq byte-compile-dest-file-function (lambda (_) (expand-file-name "dc.elc" temporary-file-directory))) (kill-emacs (if (byte-compile-file "emacs/deploy-center.el") 0 1)))' > "$tmp/bc" 2>&1; then
  echo "ok   deploy-center.el byte-compiles without a warning"
else echo "FAIL byte-compile: $(tail -3 "$tmp/bc" | tr '\n' ' ')"; rc=1; fi
exit "$rc"
