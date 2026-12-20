;;; test-lsp.el --- LSP setup assertions  -*- lexical-binding: t; -*-

;;; Commentary:

;; Asserts that the LSP setup survives a full startup of the Nix-built Emacs.
;; Loaded by test-lsp.sh, which passes the init file and the stand-in server
;; in via --eval before loading this file.
;;
;; Unlike the sibling test files, this one loads the init itself, because one
;; probe must be in place before the init runs.  lsp-protocol reads
;; LSP_USE_PLISTS the moment it first loads and fixes the plist-versus-hash-
;; table representation for the whole session, so only a hook installed ahead
;; of that load can say what the env var held at that instant and which file
;; dragged lsp-protocol in.

;;; Code:

;; lsp-mode arrives with the init this file loads at run time, so it is not
;; present at byte-compile time.  Declare what the checks touch: the
;; `defvar's mark the customs the end-to-end runs let-bind as special, so a
;; compiled `let' binds them dynamically rather than lexically (the file is
;; lexical-binding), and `declare-function' tells the compiler the functions
;; exist.  The struct-generated ones are declared file-only, as
;; `check-declare' cannot see through `cl-defstruct'.
(defvar lsp-session-file)
(defvar lsp-restart)
(defvar lsp-enable-suggest-server-download)
(declare-function lsp "lsp-mode" (&optional arg))
(declare-function lsp-get "lsp-protocol" (from key))
(declare-function lsp-register-client "lsp-mode" (client))
(declare-function lsp-stdio-connection "lsp-mode"
                  (command &optional test-command))
(declare-function lsp-workspace-folders-add "lsp-mode" (project-root))
(declare-function lsp-workspaces "lsp-mode" ())
(declare-function make-lsp-client "lsp-mode" t t)
(declare-function lsp--workspace-proc "lsp-mode" t t)
(declare-function lsp--workspace-status "lsp-mode" t t)

(defvar test-lsp--init-file nil
  "Absolute path of the Nix-installed init (default.el), set by test-lsp.sh.")

(defvar test-lsp--fake-server nil
  "Absolute path of the stand-in server, set by test-lsp.sh.")

(defvar test-lsp--failures '())
(defvar test-lsp--passes '())

(defun test-lsp--check (description condition &optional detail)
  "Record DESCRIPTION as passed when CONDITION is non-nil, else as failed.
DETAIL, when given, is printed under a failure to explain it."
  (if condition
      (push description test-lsp--passes)
    (push (if detail (format "%s\n    %s" description detail) description)
          test-lsp--failures)))

;;
;; ── Probe installed before the init runs ─────────────────────────────────────

(defvar test-lsp--protocol-load-record nil
  "What the first load of lsp-protocol looked like, or nil before it.
A plist of :file, :env (the env var's value at that instant) and :chain
\(the load/require frames that led there).")

(defun test-lsp--load-chain ()
  "Return the load/require frames on the current stack, outermost first."
  (let (chain)
    (mapbacktrace
     (lambda (_evald func args _flags)
       (when (memq func '(load load-library load-file require))
         (push (format "%s %S" func (car args)) chain))))
    chain))

(defun test-lsp--record-protocol-load (file)
  "Record the first load of lsp-protocol, if FILE is it.
Meant for `after-load-functions'; later loads are ignored."
  (when (and (null test-lsp--protocol-load-record)
             (string-match-p "/lsp-protocol\\.elc?\\'" file))
    (setq test-lsp--protocol-load-record
          (list :file file
                :env (getenv "LSP_USE_PLISTS")
                :chain (test-lsp--load-chain)))))

(add-hook 'after-load-functions #'test-lsp--record-protocol-load)

;;
;; ── Run the full init ────────────────────────────────────────────────────────

(unless (and test-lsp--init-file (file-exists-p test-lsp--init-file))
  (message "[LSP TEST] test-lsp--init-file is not set to an existing file: %S"
           test-lsp--init-file)
  (kill-emacs 2))

;; Batch start-up skips `package-activate-all', which an interactive one runs
;; before the init file.  Without the package autoloads, lsp-mode's configure
;; hook calls a void `lsp-modeline-workspace-status-mode' and its initialize
;; callback aborts half way, which no interactive session sees.
(package-activate-all)

(load test-lsp--init-file)

;;
;; ── Checks ───────────────────────────────────────────────────────────────────

(let* ((rec test-lsp--protocol-load-record)
       (chain (mapconcat (lambda (s) (concat "      " s))
                         (plist-get rec :chain) "\n")))
  (test-lsp--check
   "LSP_USE_PLISTS was set when lsp-protocol first loaded"
   (equal (plist-get rec :env) "true")
   (if rec
       (format "env var was %S at that moment; it was loaded by:\n%s"
               (plist-get rec :env) chain)
     "lsp-protocol was never loaded during init")))

(let ((pos (and (fboundp 'lsp-make-position)
                (lsp-make-position :line 1 :character 2))))
  (test-lsp--check
   "build and runtime agree on the representation (lsp-get reads it back)"
   (condition-case nil
       (equal 1 (lsp-get pos :line))
     (error nil))
   (condition-case err
       (format "lsp-make-position gave %S; lsp-get returned %S"
               pos (lsp-get pos :line))
     (error (format "lsp-make-position gave %S; lsp-get signalled %S"
                    pos err)))))

;; Only files with a compiled sibling count.  subdirs.el can never be loaded
;; compiled even though the build produces subdirs.elc: Emacs's startup loads
;; it by its source name from every load-path directory.
(let* ((site-lisp (file-name-directory
                   (or (locate-library "emacs-config-base-dir") "")))
       (as-source
        (seq-filter
         (lambda (f)
           (and (stringp f)
                (string-suffix-p ".el" f)
                (not (string= (file-name-nondirectory f) "subdirs.el"))
                (string= (file-name-directory f) site-lisp)
                (file-exists-p (concat f "c"))))
         (mapcar #'car load-history))))
  (test-lsp--check
   "no config file with a compiled form was loaded as source"
   (and (not (string= site-lisp "")) (null as-source))
   (format "loaded as source despite an .elc: %S"
           (mapcar #'file-name-nondirectory as-source))))

(test-lsp--check
 "the init turns on lsp-idle-shutdown-mode"
 (bound-and-true-p lsp-idle-shutdown-mode))

;;
;; ── End to end: a server must reach `initialized' ────────────────────────────
;;
;; This check failing is the user-visible bug itself, not a proxy: under the
;; plist mismatch the initialize response decodes into hash tables that the
;; plist-compiled accessors read as empty, the initialize callback never runs,
;; and the workspace sits in `starting' with nil capabilities, which is what a
;; Rust buffer showed in the broken session.  It drives lsp-mode's real
;; start-up path with a stand-in server (test/lsp-server-stub.sh, which answers
;; `initialize' and nothing else): client registration, command resolution
;; (where the booster advice wraps the command), the process filter, and
;; JSON/bytecode parsing, then waits for the workspace to leave `starting'.

(defun test-lsp--lsp-log-tail ()
  "Return the last part of *lsp-log*, indented for the report."
  (if (get-buffer "*lsp-log*")
      (with-current-buffer "*lsp-log*"
        (replace-regexp-in-string
         "^" "      "
         (buffer-substring-no-properties
          (max (point-min) (- (point-max) 1500)) (point-max))))
    "      (no *lsp-log* buffer)"))

(defun test-lsp--wait (seconds until)
  "Pump process output and timers until UNTIL returns non-nil or SECONDS pass."
  (let ((deadline (+ (float-time) seconds)))
    (while (and (< (float-time) deadline) (not (funcall until)))
      (accept-process-output nil 0.1))))

(defun test-lsp--server-live-p (workspace)
  "Whether the server process of WORKSPACE is still running."
  (process-live-p (lsp--workspace-proc workspace)))

(defun test-lsp--wait-started (workspace)
  "Wait up to 15 seconds for WORKSPACE to leave `starting'; return its status."
  (test-lsp--wait 15 (lambda ()
                       (not (eq (lsp--workspace-status workspace) 'starting))))
  (lsp--workspace-status workspace))

(defun test-lsp--with-scratch-workspace (body)
  "Call BODY in a scratch text-mode buffer that the stand-in server can serve.
Return what BODY returns, or the error that cut it short.  Nothing BODY
started outlives the call."
  (let* ((root (file-name-as-directory (make-temp-file "test-lsp-" t)))
         (file (expand-file-name "scratch.txt" root))
         (lsp-session-file (expand-file-name "lsp-session" root))
         ;; A dead server would otherwise prompt to restart.
         (lsp-restart 'ignore)
         (lsp-enable-suggest-server-download nil)
         ;; An error in a process filter or hook must not abort the run
         ;; before the report prints; lsp-mode logs it instead, and the
         ;; observations then tell the story.
         (debug-on-error nil))
    (with-temp-file file (insert "hello\n"))
    ;; A known workspace folder, so `lsp' neither hunts for a project nor
    ;; asks whether to import one.
    (lsp-workspace-folders-add root)
    (prog1
        (with-current-buffer (find-file-noselect file)
          (text-mode)
          (prog1 (condition-case err (funcall body) (error err))
            (seq-do (lambda (ws) (delete-process (lsp--workspace-proc ws)))
                    (seq-filter #'test-lsp--server-live-p (lsp-workspaces)))
            (set-buffer-modified-p nil)
            (kill-buffer)))
      (delete-directory root t))))

(lsp-register-client
 (make-lsp-client
  :new-connection (lsp-stdio-connection (list test-lsp--fake-server))
  :major-modes '(text-mode)
  :priority 100
  :server-id 'test-lsp-fake-server))

(defun test-lsp--e2e ()
  "Start the stand-in server on a scratch file and wait for `initialized'.
Return an alist of the workspace status (`no-workspace' when none was
created) and the server's argv, or the error that cut the run short."
  (test-lsp--with-scratch-workspace
   (lambda ()
     (lsp)
     (let ((ws (car (lsp-workspaces))))
       (list (cons 'status (if ws (test-lsp--wait-started ws) 'no-workspace))
             (cons 'command (and ws (test-lsp--server-live-p ws)
                                 (process-command
                                  (lsp--workspace-proc ws)))))))))

(let ((e2e (test-lsp--e2e)))
  (test-lsp--check
   "a server started through lsp-mode reaches `initialized' (end to end)"
   (eq (alist-get 'status e2e) 'initialized)
   (format "observed: %S\n    *lsp-log* tail:\n%s"
           e2e (test-lsp--lsp-log-tail))))

;;
;; ── Report ───────────────────────────────────────────────────────────────────

(message "")
(message "[LSP TEST] ================================================")
(dolist (p (reverse test-lsp--passes))
  (message "[LSP TEST] PASS: %s" p))
(dolist (f (reverse test-lsp--failures))
  (message "[LSP TEST] FAIL: %s" f))
(message "[LSP TEST] ================================================")
(message "[LSP TEST] %d passed, %d failed"
         (length test-lsp--passes) (length test-lsp--failures))
(kill-emacs (if test-lsp--failures 1 0))

(provide 'test-lsp)
;;; test-lsp.el ends here
