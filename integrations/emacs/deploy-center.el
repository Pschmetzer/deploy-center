;;; deploy-center.el --- What waits, builds and failed on your hosts, from the deploys CLI -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Deploy Center contributors
;; License: MIT
;; Version: 0.1.0
;; Package-Requires: ((emacs "27.1"))
;; Keywords: tools, vc
;; URL: https://deploycenter.app

;;; Commentary:

;; What failed, what builds and what waits on Vercel, Render and every other
;; host the `deploys' CLI of Deploy Center knows, inside Emacs.  It reads with
;; `deploys status --json --no-github' and `deploys changed --json'.
;;
;;   M-x deploy-center            the list (g read again, w why, l log, d deploy)
;;   M-x deploy-center-why        why a project is not live
;;   M-x deploy-center-log        its newest build log
;;   M-x deploy-center-is-live    is this commit (or #PR) live yet?
;;   M-x deploy-center-deploy     deploy a project to production; asks first
;;   (deploy-center-mode-line-mode 1)   "✗1 ⚙1 ⏳3" in the mode line
;;
;; The only command that starts anything is `deploy-center-deploy', and it
;; asks with `yes-or-no-p' before it does.  The package holds no keys.

;;; Code:

(require 'json)
(require 'seq)
(require 'subr-x)
(require 'tabulated-list)

(defgroup deploy-center nil
  "Deploy status from the deploys CLI."
  :group 'tools
  :prefix "deploy-center-")

(defcustom deploy-center-cli nil
  "Path to the deploys CLI.
Nil: $DEPLOYS, then the one inside Deploy Center.app, then deploys on PATH."
  :type '(choice (const :tag "Find it" nil) file))

(defcustom deploy-center-lang nil
  "Language of the texts: \"de\" or \"en\".
Nil: $DEPLOYS_LANG, then $LANG."
  :type '(choice (const :tag "From the environment" nil) string))

(defcustom deploy-center-refresh 300
  "Seconds before the mode line reads again.
Also how often it tries again when the CLI is missing or fails."
  :type 'integer)

(defcustom deploy-center-timeout 60
  "Seconds before a reading command is stopped.  A deploy gets 300."
  :type 'integer)

(defvar deploy-center--projects nil "The projects of the last read, sorted.")
(defvar deploy-center--counts nil "Plist (:failed :building :waiting :live) of the last read.")
(defvar deploy-center--error nil "Why the last read failed, or nil.")
(defvar deploy-center--loading nil "Non-nil while a read runs.")
(defvar deploy-center--tried 0 "When the mode line last started a read.")
(defvar deploy-center--callbacks nil "Functions waiting for the read that runs.")
(defvar deploy-center--waiting-read nil "Non-nil when the last read also got what waits.")

(defun deploy-center--de-p ()
  "Non-nil when the texts are German."
  (string-prefix-p "de" (or deploy-center-lang (getenv "DEPLOYS_LANG") (getenv "LANG") "")))

(defun deploy-center--L (en de)
  "EN or DE, in the language of the texts."
  (if (deploy-center--de-p) de en))

(defun deploy-center--exe (f)
  "F when it is an executable file."
  (and f (not (string-empty-p f)) (file-executable-p f) (not (file-directory-p f)) f))

(defun deploy-center-cli ()
  "The deploys CLI, or nil."
  (or (deploy-center--exe deploy-center-cli)
      (deploy-center--exe (getenv "DEPLOYS"))
      (deploy-center--exe "/Applications/Deploy Center.app/Contents/Resources/deploys")
      (deploy-center--exe (expand-file-name "~/Applications/Deploy Center.app/Contents/Resources/deploys"))
      (let ((exec-path (append exec-path '("/opt/homebrew/bin" "/usr/local/bin"))))
        (executable-find "deploys"))))

(defun deploy-center--missing ()
  "Say that the CLI was not found."
  (message "%s" (deploy-center--L
                 "Deploy Center: the CLI was not found. Install the app, or set deploy-center-cli or $DEPLOYS."
                 "Deploy Center: Die CLI wurde nicht gefunden. Installier die App oder setz deploy-center-cli oder $DEPLOYS.")))

(defun deploy-center--run (args callback &optional timeout)
  "Run the CLI with ARGS, without a terminal; call CALLBACK with (CODE OUT ERR).
Stops it after TIMEOUT seconds (default `deploy-center-timeout').  Nil when it
could not start."
  (let ((bin (deploy-center-cli)))
    (if (not bin)
        (progn (deploy-center--missing) nil)
      (let* ((out (generate-new-buffer " *deploys-out*"))
             (err (generate-new-buffer " *deploys-err*"))
             (process-environment (append '("NO_COLOR=1" "CLICOLOR_FORCE=") process-environment))
             (proc nil) (timer nil) (timed-out nil))
        (setq proc
              (make-process
               :name "deploys" :buffer out :stderr err :noquery t
               :connection-type 'pipe
               :command (cons bin args)
               :sentinel
               (lambda (p _event)
                 (unless (process-live-p p)
                   (when timer (cancel-timer timer))
                   ;; Stopped by the time limit: exit 124 (as timeout(1)), so a caller can tell "no answer" from "refused".
                   (let ((code (if timed-out 124 (process-exit-status p)))
                         (o (with-current-buffer out (buffer-string)))
                         (e (if timed-out (deploy-center--L "no answer in time" "keine Antwort in der Zeit")
                              (with-current-buffer err (buffer-string)))))
                     (kill-buffer out)
                     (let ((ep (get-buffer-process err))) (when ep (delete-process ep)))
                     (kill-buffer err)
                     (funcall callback code o e))))))
        ;; The CLI reads nothing; a fast one can be gone before this, which is fine.
        (ignore-errors (process-send-eof proc))
        (setq timer (run-at-time (or timeout deploy-center-timeout) nil
                                 (lambda () (when (process-live-p proc) (setq timed-out t) (kill-process proc)))))
        proc))))

(defun deploy-center--json (s)
  "S as a list of alists, or nil."
  (condition-case nil
      (let ((json-array-type 'list) (json-object-type 'alist) (json-key-type 'symbol)
            (json-false nil) (json-null nil))
        (let ((v (json-read-from-string s))) (and (listp v) v)))
    (error nil)))

(defun deploy-center--failed-p (s)
  "Non-nil when status S failed.
The phase the CLI gives decides; else the raw state (CRASHED, UNHEALTHY, ABANDONED and rejected are failed too)."
  (let ((ph (alist-get 'phase s)))
    (if (stringp ph) (string= ph "failed")
      (let ((st (downcase (format "%s" (or (alist-get 'state s) "")))))
        (string-match-p "fail\\|error\\|crash\\|unhealthy\\|degraded\\|abandon\\|reject" st)))))

(defun deploy-center--merge (status changed)
  "Rows from STATUS and CHANGED: failed, building, waiting, live; each by name."
  (let ((waiting (make-hash-table :test 'equal)) (names (make-hash-table :test 'equal)) rows)
    (dolist (c changed)
      (when (and (listp c) (alist-get 'platform c) (alist-get 'name c))
        (puthash (format "%s:%s" (alist-get 'platform c) (alist-get 'name c)) c waiting)))
    (dolist (s status)
      (when (and (listp s) (alist-get 'name s) (alist-get 'platform s))
        (let* ((name (alist-get 'name s)) (plat (alist-get 'platform s))
               (w (gethash (format "%s:%s" plat name) waiting))
               (kind (cond ((deploy-center--failed-p s) 'failed)
                           ((eq (alist-get 'building s) t) 'building)
                           (w 'waiting)
                           (t 'live))))
          (puthash name (1+ (gethash name names 0)) names)
          (push (list :name name :platform plat :ref name :kind kind
                      :commits (let ((n (and w (alist-get 'pendingCommits w)))) (and (numberp n) n))
                      :known (and changed t)
                      :sha (let ((s (and w (alist-get 'headSha w))))
                             (and (stringp s) (string-match-p "\\`[0-9a-fA-F]\\{7,40\\}\\'" s) s)))
                rows))))
    (dolist (r rows)
      (when (> (gethash (plist-get r :name) names) 1)
        (plist-put r :ref (format "%s:%s" (plist-get r :platform) (plist-get r :name)))))
    (let ((rank (lambda (k) (pcase k ('failed 1) ('building 2) ('waiting 3) (_ 4)))))
      (sort rows (lambda (a b)
                   (let ((ra (funcall rank (plist-get a :kind))) (rb (funcall rank (plist-get b :kind))))
                     (if (/= ra rb) (< ra rb)
                       (string< (plist-get a :ref) (plist-get b :ref)))))))))

(defun deploy-center--count (rows)
  "Plist of counts per kind in ROWS."
  (let ((c (list :failed 0 :building 0 :waiting 0 :live 0)))
    (dolist (r rows c)
      (let ((k (intern (format ":%s" (plist-get r :kind)))))
        (plist-put c k (1+ (plist-get c k)))))))

(defun deploy-center-refresh (&optional callback)
  "Read the projects again; then call CALLBACK with t or nil.
A second call while one runs only adds its CALLBACK."
  (interactive)
  (when callback (push callback deploy-center--callbacks))
  (unless deploy-center--loading
    (setq deploy-center--loading t)
    (let ((finish (lambda (ok)
                    (setq deploy-center--loading nil)
                    (let ((cbs (reverse deploy-center--callbacks)))
                      (setq deploy-center--callbacks nil)
                      (dolist (f cbs) (funcall f ok)))
                    (force-mode-line-update t))))
      (unless (deploy-center--run
               '("status" "--json" "--no-github")
               (lambda (code out _err)
                 (let ((status (deploy-center--json out)))
                   (if (or (not (listp status)) (and (/= code 0) (null status)) (string-empty-p (string-trim out)))
                       (progn
                         (setq deploy-center--error
                               (deploy-center--L "could not read the projects (run deploys status in a terminal to see why)"
                                                 "konnte die Projekte nicht lesen (deploys status im Terminal zeigt, warum)"))
                         (funcall finish nil))
                     (unless (deploy-center--run
                              '("changed" "--json")
                              (lambda (ccode cout _cerr)
                                (let ((changed (and (= ccode 0) (deploy-center--json cout))))
                                  (setq deploy-center--projects
                                        (deploy-center--merge status (and (= ccode 0) (or changed '()))))
                                  ;; A failed `changed' reads as nothing waiting, and the rows say so.
                                  (when (/= ccode 0)
                                    (dolist (r deploy-center--projects) (plist-put r :known nil)))
                                  (setq deploy-center--waiting-read (and (= ccode 0) (string-prefix-p "[" (string-trim cout)))
                                        deploy-center--counts (deploy-center--count deploy-center--projects)
                                        deploy-center--error nil)
                                  (funcall finish t))))
                       (funcall finish nil))))))
        (funcall finish nil)))))

(defun deploy-center-mode-line ()
  "\"✗1 ⚙1 ⏳3\", or \"\" while everything is live.  Never waits."
  (when (and (not deploy-center--loading)
             (>= (- (float-time) deploy-center--tried) deploy-center-refresh))
    (setq deploy-center--tried (float-time))
    (when (deploy-center-cli) (deploy-center-refresh)))
  (let ((c deploy-center--counts))
    (if (not c) ""
      (string-join
       (delq nil (list (and (> (plist-get c :failed) 0) (format "✗%d" (plist-get c :failed)))
                       (and (> (plist-get c :building) 0) (format "⚙%d" (plist-get c :building)))
                       (and (> (plist-get c :waiting) 0) (format "⏳%d" (plist-get c :waiting)))))
       " "))))

(defconst deploy-center--mode-line-entry '(:eval (let ((s (deploy-center-mode-line))) (if (string-empty-p s) "" (concat " " s " ")))))

;;;###autoload
(define-minor-mode deploy-center-mode-line-mode
  "Show failed, building and waiting projects in the mode line."
  :global t :group 'deploy-center
  (setq global-mode-string (delete deploy-center--mode-line-entry (or global-mode-string '(""))))
  (when deploy-center-mode-line-mode
    (setq global-mode-string (append global-mode-string (list deploy-center--mode-line-entry)))))

(defun deploy-center--show (name code out err)
  "Show OUT (or ERR) in the buffer NAME; q closes it."
  (let ((buf (get-buffer-create name)))
    (with-current-buffer buf
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert (let ((t1 (string-trim-right (if (string-empty-p out) err out))))
                  (if (string-empty-p t1) (format (deploy-center--L "(no output, exit %d)" "(keine Ausgabe, Exit %d)") code) t1)))
        (goto-char (point-min)))
      (special-mode))
    (display-buffer buf)
    buf))

(defun deploy-center--read-project (prompt)
  "Read a project name with PROMPT, completing from the last read."
  (completing-read prompt (mapcar (lambda (r) (plist-get r :ref)) deploy-center--projects)))

;;;###autoload
(defun deploy-center-why (ref)
  "Why the project REF is not live (`deploys why')."
  (interactive (list (deploy-center--read-project (deploy-center--L "Why is it not live: " "Warum nicht live: "))))
  (deploy-center--run (list "why" ref) (lambda (code out err) (deploy-center--show "*deploys why*" code out err))))

;;;###autoload
(defun deploy-center-log (ref)
  "The newest build log of REF (`deploys logs')."
  (interactive (list (deploy-center--read-project (deploy-center--L "Build log of: " "Build-Log von: "))))
  (deploy-center--run (list "logs" ref) (lambda (code out err) (deploy-center--show "*deploys log*" code out err))))

;;;###autoload
(defun deploy-center-is-live (ref)
  "Whether the commit or pull request REF is live yet (`deploys is-live').
Empty: HEAD of the repo in `default-directory'."
  (interactive (list (read-string (deploy-center--L "Commit or #PR (empty: HEAD): " "Commit oder #PR (leer: HEAD): "))))
  (when (string-empty-p ref)
    (setq ref (string-trim (with-output-to-string
                             (with-current-buffer standard-output
                               (unless (eq 0 (process-file "git" nil t nil "rev-parse" "HEAD")) (erase-buffer)))))))
  (cond
   ((string-empty-p ref)
    (message "%s" (deploy-center--L "Not in a git repo. Give a commit or #42." "Kein Git-Repo. Gib einen Commit oder #42 an.")))
   ((not (or (string-match-p "\\`[0-9a-fA-F]\\{7,40\\}\\'" ref) (string-match-p "\\`#[0-9]+\\'" ref)))
    (message "%s" (deploy-center--L "A commit (7 to 40 hex characters) or #42" "Ein Commit (7 bis 40 Hex-Zeichen) oder #42")))
   (t (deploy-center--run (list "is-live" ref) (lambda (code out err) (deploy-center--show "*deploys is-live*" code out err))))))

(defun deploy-center--find (ref)
  "The project REF of the last read."
  (or (seq-find (lambda (r) (or (equal (plist-get r :ref) ref)
                                (equal (format "%s:%s" (plist-get r :platform) (plist-get r :name)) ref)))
                deploy-center--projects)
      (seq-find (lambda (r) (equal (plist-get r :name) ref)) deploy-center--projects)))

;; The waiting head of P, when its host can deploy a given commit (`deploys providers --json': caps.sha).
(defun deploy-center--pin (p)
  (let ((sha (plist-get p :sha)))
    (and sha
         (let ((hosts (deploy-center--json
                       (with-output-to-string
                         (with-current-buffer standard-output
                           (ignore-errors (process-file (or (deploy-center-cli) "deploys") nil t nil "providers" "--json")))))))
           (seq-find (lambda (h) (and (equal (or (alist-get 'id h) (alist-get 'name h)) (plist-get p :platform))
                                      (eq (alist-get 'sha (alist-get 'caps h)) t)))
                     hosts))
         sha)))

;;;###autoload
(defun deploy-center-deploy (ref)
  "Deploy REF to production, after asking: `deploys <host> deploy <name>'."
  (interactive (list (deploy-center--read-project (deploy-center--L "Deploy: " "Deployen: "))))
  (let ((go (lambda (p)
              (let ((sha (deploy-center--pin p)))
              (if (not (yes-or-no-p (format (deploy-center--L "Deploy %s (%s) to production now? It builds what is on its branch.%s "
                                                              "%s (%s) jetzt in Produktion deployen? Es baut, was auf seinem Branch liegt.%s ")
                                            (plist-get p :name) (plist-get p :platform)
                                            (if sha (concat (deploy-center--L " (commit " " (Commit ") (substring sha 0 7) ")") ""))))
                  (message "%s" (deploy-center--L "Nothing was started." "Nichts wurde gestartet."))
                (message "%s%s …" (deploy-center--L "Starting " "Starte ") (plist-get p :name))
                (deploy-center--run
                 (append (list (plist-get p :platform) "deploy" (plist-get p :name) "--yes") (and sha (list "--sha" sha)))
                 (lambda (code out err)
                   (cond
                    ((= code 0) (message "%s%s" (deploy-center--L "Started: " "Gestartet: ") (plist-get p :name)))
                    ;; Stopped after 300 s: the host may have started the build all the same. Not "did not start".
                    ((= code 124)
                     (message "%s: %s" (plist-get p :name)
                              (deploy-center--L "no answer after 300 s; it may have started. Look at the list before you start it again."
                                                "keine Antwort nach 300 s; vielleicht ist es gestartet. Schau in die Liste, bevor du es noch einmal startest.")))
                    (t
                     (let* ((txt (string-trim (if (string-empty-p (string-trim err)) out err)))
                            (last (car (last (split-string txt "\n" t)))))
                       (message "%s: %s" (plist-get p :name)
                                (or last (format (deploy-center--L "did not start (exit %d)" "nicht gestartet (Exit %d)") code))))))
                   (deploy-center-refresh #'deploy-center--redraw))
                 300))))))
    ;; Always read again: the commit that is asked about must be the one waiting now, not the one of the last
    ;; refresh (hours old, and pinning it would put older code live).
    (deploy-center-refresh
     (lambda (ok)
       (if (not (and ok deploy-center--waiting-read))
           (message "%s" (deploy-center--L "Could not read what is waiting. Nothing was started."
                                           "Konnte nicht lesen, was wartet. Nichts wurde gestartet."))
         (let ((q (deploy-center--find ref)))
           (if q (funcall go q)
             (message "%s%s" (deploy-center--L "No project named " "Kein Projekt namens ") ref))))))))

(defun deploy-center--label (r)
  "Icon and text of row R."
  (pcase (plist-get r :kind)
    ('failed (list "✗" (deploy-center--L "failed" "fehlgeschlagen")))
    ('building (list "⚙" (deploy-center--L "building" "baut")))
    ('waiting (list "⏳" (if (plist-get r :commits)
                            (let ((n (plist-get r :commits)))
                              (format (if (eql n 1) (deploy-center--L "%d commit waiting" "%d Commit wartet")
                                        (deploy-center--L "%d commits waiting" "%d Commits warten"))
                                      n))
                          (deploy-center--L "waiting" "wartet"))))
    (_ (list "✓" (if (plist-get r :known) "live" (deploy-center--L "live (waiting not read)" "live (Wartendes nicht gelesen)"))))))

(defun deploy-center--entries ()
  "Tabulated list entries of the last read."
  (mapcar (lambda (r)
            (let ((l (deploy-center--label r)))
              (list (plist-get r :ref) (vector (car l) (plist-get r :ref) (format "%s" (plist-get r :platform)) (cadr l)))))
          deploy-center--projects))

(defun deploy-center--redraw (&rest _)
  "Redraw the list buffer, if it is open."
  (let ((buf (get-buffer "*Deploy Center*")))
    (when (buffer-live-p buf)
      (with-current-buffer buf
        (setq tabulated-list-entries (deploy-center--entries))
        (tabulated-list-print t)
        (setq header-line-format
              (concat " " (or deploy-center--error
                              (let ((s (deploy-center-mode-line))) (if (string-empty-p s) "" (concat s "  "))))
                      (deploy-center--L "g refresh · w why · l log · d deploy · q close"
                                        "g neu laden · w warum · l Log · d deployen · q schließen")))))))

(defun deploy-center--row ()
  "The project ref at point."
  (or (tabulated-list-get-id) (user-error "%s" (deploy-center--L "No project on this line" "Kein Projekt in dieser Zeile"))))

(defvar deploy-center-list-mode-map
  (let ((m (make-sparse-keymap)))
    (define-key m (kbd "w") (lambda () (interactive) (deploy-center-why (deploy-center--row))))
    (define-key m (kbd "l") (lambda () (interactive) (deploy-center-log (deploy-center--row))))
    (define-key m (kbd "d") (lambda () (interactive) (deploy-center-deploy (deploy-center--row))))
    (define-key m (kbd "RET") (lambda () (interactive) (deploy-center-why (deploy-center--row))))
    m)
  "Keys of the Deploy Center list.")

(define-derived-mode deploy-center-list-mode tabulated-list-mode "Deploys"
  "The projects of Deploy Center: failed, building, waiting, live."
  (setq tabulated-list-format [("" 2 nil) ("Project" 24 nil) ("Host" 12 nil) ("State" 30 nil)])
  (setq tabulated-list-padding 1)
  (setq-local revert-buffer-function (lambda (&rest _) (deploy-center-refresh #'deploy-center--redraw)))
  (tabulated-list-init-header))

;;;###autoload
(defun deploy-center ()
  "Show what failed, builds and waits."
  (interactive)
  (if (not (deploy-center-cli)) (deploy-center--missing)
    (let ((buf (get-buffer-create "*Deploy Center*")))
      (with-current-buffer buf (deploy-center-list-mode))
      (deploy-center--redraw)
      (pop-to-buffer buf)
      (deploy-center-refresh #'deploy-center--redraw))))

(defun deploy-center--reset ()
  "Forget what was read (for tests)."
  (setq deploy-center--projects nil deploy-center--counts nil deploy-center--error nil
        deploy-center--loading nil deploy-center--tried 0 deploy-center--callbacks nil))

(provide 'deploy-center)
;;; deploy-center.el ends here
