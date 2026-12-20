;;; lsp-idle-shutdown-tests.el --- ERT tests  -*- lexical-binding: t; -*-

;;; Commentary:

;; Drives lsp-mode for real against a stand-in stdio server
;; (lsp-server-stub.sh, next to this file).  Run through
;; lsp-idle-shutdown-tests.sh, which supplies an Emacs that has lsp-mode and
;; activates its packages the way an interactive start-up does.

;;; Code:

(require 'ert)
(require 'lsp-mode)
(require 'lsp-idle-shutdown)

;; Nothing here is shared with test-lsp.el: this file leaves with the package
;; and that one stays with the config.  The helpers below mirror its own.

(defconst lsp-idle-shutdown-test--server
  (expand-file-name "lsp-server-stub.sh"
                    (file-name-directory (or load-file-name buffer-file-name)))
  "Absolute path of the stand-in LSP server.")

(lsp-register-client
 (make-lsp-client
  :new-connection (lsp-stdio-connection (list lsp-idle-shutdown-test--server))
  :major-modes '(text-mode)
  :priority 100
  :server-id 'lsp-idle-shutdown-test-server))

(defun lsp-idle-shutdown-test--wait (seconds &optional until)
  "Pump process output and timers for SECONDS, or until UNTIL returns non-nil.
Return what UNTIL returned, or t when there is no UNTIL."
  (let ((deadline (+ (float-time) seconds))
        (done nil))
    (while (and (not done) (< (float-time) deadline))
      (accept-process-output nil 0.1)
      (when until
        (setq done (funcall until))))
    (or done (null until))))

(defun lsp-idle-shutdown-test--server-live-p (workspace)
  "Whether the server process of WORKSPACE is still running."
  (process-live-p (lsp--workspace-proc workspace)))

(defun lsp-idle-shutdown-test--wait-started (workspace)
  "Wait up to 15 seconds for WORKSPACE to leave `starting'; return its status."
  (lsp-idle-shutdown-test--wait
   15 (lambda () (not (eq (lsp--workspace-status workspace) 'starting))))
  (lsp--workspace-status workspace))

(defun lsp-idle-shutdown-test--hooked-p ()
  "Whether the mode's stamp function sits on both lsp-mode hooks."
  (and (memq #'lsp-idle-shutdown--touch lsp-after-initialize-hook)
       (memq #'lsp-idle-shutdown--touch lsp-on-idle-hook)
       t))

(defun lsp-idle-shutdown-test--call-with-workspace (body)
  "Start the stand-in server on a scratch file; call BODY with its workspace.
The mode is on with a one-second sweep for the duration, the buffer is
current, and nothing BODY started outlives the call."
  (let* ((root (file-name-as-directory
                (make-temp-file "lsp-idle-shutdown-test-" t)))
         (file (expand-file-name "scratch.txt" root))
         (lsp-session-file (expand-file-name "lsp-session" root))
         ;; A dead server would otherwise prompt to restart.
         (lsp-restart 'ignore)
         (lsp-enable-suggest-server-download nil)
         (lsp-idle-shutdown-check-interval 1))
    (with-temp-file file (insert "hello\n"))
    ;; `lsp' hunts for a project, or asks whether to import one, unless the
    ;; folder is already known.
    (lsp-workspace-folders-add root)
    (lsp-idle-shutdown-mode 1)
    (unwind-protect
        (with-current-buffer (find-file-noselect file)
          (text-mode)
          (unwind-protect
              (progn
                (lsp)
                (let ((ws (car (lsp-workspaces))))
                  (should (eq 'initialized
                              (lsp-idle-shutdown-test--wait-started ws)))
                  (funcall body ws)))
            (seq-do (lambda (ws) (delete-process (lsp--workspace-proc ws)))
                    (seq-filter #'lsp-idle-shutdown-test--server-live-p
                                (lsp-workspaces)))
            (set-buffer-modified-p nil)
            (kill-buffer)))
      (lsp-idle-shutdown-mode -1)
      (delete-directory root t))))

(defun lsp-idle-shutdown-test--wait-for-drop (workspace)
  "Let WORKSPACE go silent past a 2s timeout; return non-nil once it is gone.
Gone means its server has exited and the buffer no longer lists it, which
is due within the timeout plus one sweep period."
  (let ((lsp-idle-shutdown-timeout 2))
    (lsp-idle-shutdown-test--wait
     6 (lambda ()
         (and (not (lsp-idle-shutdown-test--server-live-p workspace))
              (null (lsp-workspaces)))))))

;;; The clock on its own

(ert-deftest lsp-idle-shutdown-test-unstamped-workspace-is-not-idle ()
  "A workspace whose server has not initialized has no clock to run out."
  (let ((lsp-idle-shutdown-timeout 1))
    (should-not (lsp-idle-shutdown--idle-p (make-lsp--workspace)))))

(ert-deftest lsp-idle-shutdown-test-idle-follows-stamp-and-timeout ()
  "A stamp older than the timeout means idle; a nil timeout never does."
  (let ((ws (make-lsp--workspace)))
    (puthash ws (- (float-time) 10) lsp-idle-shutdown--last-activity)
    (unwind-protect
        (progn
          (let ((lsp-idle-shutdown-timeout 5))
            (should (lsp-idle-shutdown--idle-p ws)))
          (let ((lsp-idle-shutdown-timeout 60))
            (should-not (lsp-idle-shutdown--idle-p ws)))
          (let ((lsp-idle-shutdown-timeout nil))
            (should-not (lsp-idle-shutdown--idle-p ws))))
      (remhash ws lsp-idle-shutdown--last-activity))))

(ert-deftest lsp-idle-shutdown-test-mode-installs-and-removes-its-parts ()
  "Enabling the mode installs its hooks and timer; disabling removes them."
  (let ((lsp-idle-shutdown-check-interval 1))
    (unwind-protect
        (progn
          (lsp-idle-shutdown-mode 1)
          (let ((timer lsp-idle-shutdown--timer))
            (should (memq timer timer-list))
            (should (lsp-idle-shutdown-test--hooked-p))
            (lsp-idle-shutdown-mode -1)
            (should-not lsp-idle-shutdown--timer)
            (should-not (memq timer timer-list))
            (should-not (lsp-idle-shutdown-test--hooked-p))))
      (lsp-idle-shutdown-mode -1))))

;;; End to end against the stand-in server

(ert-deftest lsp-idle-shutdown-test-nil-timeout-keeps-server ()
  "A nil timeout leaves a server alone through several sweeps."
  (lsp-idle-shutdown-test--call-with-workspace
   (lambda (ws)
     (let ((lsp-idle-shutdown-timeout nil))
       (lsp-idle-shutdown-test--wait 2.5)
       (should (lsp-idle-shutdown-test--server-live-p ws))))))

(ert-deftest lsp-idle-shutdown-test-commands-postpone-drop ()
  "Commands spaced under the timeout keep the server past it.
Three commands 1.2s apart: 3.6s pass, beyond the 3s by which silence would
have dropped the server, but it never sees 2s of silence."
  (lsp-idle-shutdown-test--call-with-workspace
   (lambda (ws)
     (let ((lsp-idle-shutdown-timeout 2))
       (dotimes (_ 3)
         (run-hooks 'lsp-on-idle-hook)
         (lsp-idle-shutdown-test--wait 1.2))
       (should (lsp-idle-shutdown-test--server-live-p ws))))))

(ert-deftest lsp-idle-shutdown-test-silence-drops-server ()
  "Silence past the timeout shuts the server down and detaches its buffer."
  (lsp-idle-shutdown-test--call-with-workspace
   (lambda (ws)
     (should (lsp-idle-shutdown-test--wait-for-drop ws))
     (should (memq #'lsp-idle-shutdown--resume-on-command post-command-hook)))))

(ert-deftest lsp-idle-shutdown-test-next-command-reconnects ()
  "The next command in a dropped buffer starts a new server."
  (lsp-idle-shutdown-test--call-with-workspace
   (lambda (ws)
     (should (lsp-idle-shutdown-test--wait-for-drop ws))
     ;; Only the buffer's own hook functions stand in for the command: the
     ;; global ones belong to an interactive session.
     (should (local-variable-p 'post-command-hook))
     (mapc #'funcall (remq t post-command-hook))
     (let ((new (car (lsp-workspaces))))
       (should new)
       (should-not (eq new ws))
       (should (eq 'initialized
                   (lsp-idle-shutdown-test--wait-started new)))))))

(ert-deftest lsp-idle-shutdown-test-mode-off-leaves-idle-server-alone ()
  "With the mode off, an idle server runs on."
  (lsp-idle-shutdown-test--call-with-workspace
   (lambda (ws)
     (lsp-idle-shutdown-mode -1)
     (let ((lsp-idle-shutdown-timeout 1))
       (lsp-idle-shutdown-test--wait 3)
       (should (lsp-idle-shutdown-test--server-live-p ws))))))

(provide 'lsp-idle-shutdown-tests)
;;; lsp-idle-shutdown-tests.el ends here
