;;; lsp-idle-shutdown.el --- Drop idle LSP servers  -*- lexical-binding: t; -*-

;; Author: Logan Barnett
;; Version: 0.1.0
;; Package-Requires: ((emacs "27.1") (dash "2.18.0") (lsp-mode "8.0.0"))
;; Keywords: convenience, tools

;;; Commentary:

;; A language server holds its memory for the eternity of the Emacs session, and
;; LSP servers hold a lot of memory.  With `lsp-idle-shutdown-mode' on, a server
;; whose buffers see no command for `lsp-idle-shutdown-timeout' seconds is shut
;; down, and each of its buffers reconnects on the next command run in it.
;;
;; Activity means commands.  lsp-mode's `lsp-on-idle-hook' fires after a
;; command, or a text change, in a managed buffer, and only while that
;; buffer is current.  Traffic the server generates on its own, file
;; watchers, and timers in other buffers never count.

;;; Code:

(require 'dash)
(require 'lsp-mode)
(require 'seq)

(defgroup lsp-idle-shutdown nil
  "Shut down LSP servers left idle."
  :group 'lsp-mode
  :prefix "lsp-idle-shutdown-")

(defcustom lsp-idle-shutdown-timeout 3600
  "Seconds without a command in its buffers before an LSP server is dropped.
nil keeps servers for the whole session; an hour is arbitrary.  A buffer
whose server was dropped reconnects on the next command run in it."
  :type '(choice (const :tag "Never" nil) (number :tag "Seconds")))

(defcustom lsp-idle-shutdown-check-interval 60
  "Seconds between sweeps for idle workspaces.  60 is arbitrary.
Takes effect the next time `lsp-idle-shutdown-mode' is enabled."
  :type 'number)

(defvar lsp-idle-shutdown--timer nil
  "The repeating sweep for idle workspaces while the mode is on.")

(defvar lsp-idle-shutdown--last-activity
  ;; lsp-mode's workspace metadata is one table per session despite its name, so
  ;; the stamps live here.  Weak keys let a dropped workspace leave the table on
  ;; its own.
  (make-hash-table :test 'eq :weakness 'key)
  "Workspace to `float-time' of the last command run in one of its buffers.")

(defun lsp-idle-shutdown--touch ()
  "Stamp the current buffer's workspaces with the time of this command.
Under `lsp-after-initialize-hook' the current workspace is the one that
just initialized, which starts its clock."
  (dolist (ws (lsp-workspaces))
    (puthash ws (float-time) lsp-idle-shutdown--last-activity)))

(defun lsp-idle-shutdown--idle-seconds (workspace)
  "Seconds since the last command in a buffer of WORKSPACE.
nil before its server has initialized."
  (when-let* ((last (gethash workspace lsp-idle-shutdown--last-activity)))
    (- (float-time) last)))

(defun lsp-idle-shutdown--idle-p (workspace)
  "Whether WORKSPACE has gone `lsp-idle-shutdown-timeout' without a command.
Never, while the timeout is nil."
  (when-let* ((timeout lsp-idle-shutdown-timeout)
              (idle (lsp-idle-shutdown--idle-seconds workspace)))
    (>= idle timeout)))

(defun lsp-idle-shutdown--resume-on-command ()
  "Reconnect the current buffer to its servers, then stand down.
Installed on a buffer's `post-command-hook' when one of its workspaces is
dropped for inactivity, so the server comes back the moment the buffer is
used.  It reconnects even when another server still serves the buffer:
that survivor would otherwise keep the buffer active and the dropped
server gone for good.  lsp-mode's own restart after a crash does the
same."
  (remove-hook 'post-command-hook #'lsp-idle-shutdown--resume-on-command t)
  (lsp))

(defun lsp-idle-shutdown--drop (workspace)
  "Shut WORKSPACE down, leaving its buffers to reconnect on their next command."
  (lsp--info "Dropping %s after %d minutes without a command"
             (lsp--workspace-print workspace)
             (/ (lsp-idle-shutdown--idle-seconds workspace) 60))
  ;; A server slow to exit is still in the session at the next sweep.  Removing
  ;; its stamp first keeps it from being dropped twice.
  (remhash workspace lsp-idle-shutdown--last-activity)
  (->> (lsp--workspace-buffers workspace)
       (seq-filter #'lsp-buffer-live-p)
       (mapc (lambda (buffer)
               (lsp-with-current-buffer buffer
                 (add-hook 'post-command-hook
                           #'lsp-idle-shutdown--resume-on-command nil t)))))
  (lsp-workspace-shutdown workspace))

(defun lsp-idle-shutdown--sweep ()
  "Shut down every workspace idle past `lsp-idle-shutdown-timeout'."
  (->> (lsp--session-workspaces (lsp-session))
       (seq-filter #'lsp-idle-shutdown--idle-p)
       (mapc #'lsp-idle-shutdown--drop)))

;;;###autoload
(define-minor-mode lsp-idle-shutdown-mode
  "Shut down LSP servers whose buffers go `lsp-idle-shutdown-timeout' unused.
Each buffer of a dropped server reconnects on the next command run in it."
  :global t
  :group 'lsp-idle-shutdown
  (when lsp-idle-shutdown--timer
    (cancel-timer lsp-idle-shutdown--timer)
    (setq lsp-idle-shutdown--timer nil))
  (cond
   (lsp-idle-shutdown-mode
    (add-hook 'lsp-after-initialize-hook #'lsp-idle-shutdown--touch)
    (add-hook 'lsp-on-idle-hook #'lsp-idle-shutdown--touch)
    (setq lsp-idle-shutdown--timer
          (run-with-timer lsp-idle-shutdown-check-interval
                          lsp-idle-shutdown-check-interval
                          #'lsp-idle-shutdown--sweep)))
   (t
    (remove-hook 'lsp-after-initialize-hook #'lsp-idle-shutdown--touch)
    (remove-hook 'lsp-on-idle-hook #'lsp-idle-shutdown--touch)
    (clrhash lsp-idle-shutdown--last-activity))))

(provide 'lsp-idle-shutdown)
;;; lsp-idle-shutdown.el ends here
