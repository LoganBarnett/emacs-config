;;; test-org-return.el --- Enter never evaluates babel; C-c C-c does  -*- lexical-binding: t; -*-

;;; Commentary:

;; Loaded by test-org-return.sh after the full init has run.
;;
;; `test-or--press-return' emulates the <return> to RET translation that a GUI
;; frame performs and batch Emacs cannot.  A GUI frame delivers Enter as
;; <return> and falls back to RET only when no active keymap binds <return>;
;; without a frame, nothing performs that fallback.

;;; Code:

(require 'evil)
(require 'org)

(defvar test-or--failures '()
  "Descriptions of checks that failed, most recent first.")
(defvar test-or--passes '()
  "Descriptions of checks that passed, most recent first.")

(defvar test-or--ran nil
  "Non-nil once the fixture's source block has been evaluated.")

;; Evaluation is allowed without asking: the checks are about what Enter and
;; C-c C-c do, not about the confirmation policy.
(setq org-confirm-babel-evaluate nil)

;; The source block must still evaluate after Enter has split the URL across
;; two lines, so the URL sits in a string literal, which stays valid Lisp across
;; lines.
(defconst test-or--fixture
  "* heading
#+name: probe
#+begin_src emacs-lisp :results none
(setq test-or--ran \"https://example.invalid/\")
#+end_src

#+call: probe() :results none

[[target]]

<<target>>
"
  "Org text the checks press Enter in.")

(defun test-or--check (description condition)
  "Record DESCRIPTION as passed when CONDITION is non-nil, else as failed."
  (if condition
      (push description test-or--passes)
    (push description test-or--failures)))

(defun test-or--arrange (text state)
  "Prepare a key press at the start of TEXT in evil STATE."
  (goto-char (point-min))
  (search-forward text)
  (goto-char (match-beginning 0))
  (evil-change-state state)
  (setq test-or--ran nil))

(defun test-or--press-return ()
  "Run the command Enter is bound to in the current evil state.
An error the command signals is recorded as a failure rather than aborting
the remaining checks; it is an outcome of the key press like any other."
  (condition-case err
      (call-interactively (or (key-binding [return]) (key-binding (kbd "RET"))))
    (error (push (format "Enter signaled: %s" (error-message-string err))
                 test-or--failures))))

(defun test-or--line-of (text)
  "Return the line number on which TEXT begins."
  (save-excursion
    (goto-char (point-min))
    (search-forward text)
    (line-number-at-pos (match-beginning 0))))

(with-current-buffer (get-buffer-create "test-org-return.org")
  (insert test-or--fixture)
  (org-mode)

  (test-or--arrange "example.invalid" 'normal)
  (test-or--press-return)
  (test-or--check
   "Enter in normal state on a source block does not evaluate it"
   (not test-or--ran))

  (test-or--arrange "#+call:" 'normal)
  (test-or--press-return)
  (test-or--check
   "Enter in normal state on a babel call does not evaluate it"
   (not test-or--ran))

  (test-or--arrange "[[target]]" 'normal)
  (test-or--press-return)
  (test-or--check
   "Enter in normal state on a link follows it"
   (= (line-number-at-pos) (test-or--line-of "<<target>>")))

  (test-or--arrange "example.invalid" 'insert)
  (let ((lines (count-lines (point-min) (point-max))))
    (test-or--press-return)
    (test-or--check
     "Enter in insert state on a URL inside a source block inserts a newline"
     (= (count-lines (point-min) (point-max)) (1+ lines)))
    (test-or--check
     "Enter in insert state on a URL inside a source block does not evaluate it"
     (not test-or--ran)))

  (test-or--arrange "example.invalid" 'normal)
  (call-interactively (key-binding (kbd "C-c C-c")))
  (test-or--check
   "C-c C-c on a source block evaluates it"
   test-or--ran))

(message "")
(message "[ORG RETURN TEST] ==============================================")
(dolist (p (reverse test-or--passes))
  (message "[ORG RETURN TEST] PASS: %s" p))
(dolist (f (reverse test-or--failures))
  (message "[ORG RETURN TEST] FAIL: %s" f))
(message "[ORG RETURN TEST] ==============================================")
(message "[ORG RETURN TEST] %d passed, %d failed"
         (length test-or--passes) (length test-or--failures))
(kill-emacs (if test-or--failures 1 0))

(provide 'test-org-return)
;;; test-org-return.el ends here
