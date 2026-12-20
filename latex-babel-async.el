;;; latex-babel-async.el --- Run blocks in a child Emacs -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Blaine Mooers

;; Author: Blaine Mooers <blaine-mooers@ou.edu>
;; URL: https://github.com/MooersLab/latex-babel-el

;; This file is not part of GNU Emacs.
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; A block with :async yes runs in a second Emacs process, so you can
;; keep writing while it works, like putting a sample in the
;; centrifuge and going back to the bench.  This file is the
;; centrifuge: it starts the child Emacs, hands it one Lisp form,
;; reads the value that the form returns, and calls a function with
;; that value when the child is done.  latex-babel-exec.el decides
;; which blocks run this way and writes their results.
;;
;; The child starts with `emacs -Q --batch', the same `load-path' as
;; this Emacs, and the values of `latex-babel-async-variables'.  It
;; shares nothing else, so a block that needs a :session runs in this
;; Emacs instead.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
;; For the `latex-babel' customization group.
(require 'latex-babel-project)

(defcustom latex-babel-async-emacs nil
  "Emacs program that runs :async blocks, or nil for the running Emacs."
  :type '(choice (const :tag "The running Emacs" nil) file)
  :group 'latex-babel)

(defcustom latex-babel-async-variables
  '(org-babel-python-command python-shell-interpreter org-babel-R-command
    org-babel-julia-command org-babel-sh-command shell-file-name
    org-babel-default-header-args)
  "Variables whose values are copied into the child Emacs of an :async block.
Only variables that are bound in this Emacs and whose values can be
printed and read back are copied.  Add the variables that your
language backends read, such as the name of an interpreter."
  :type '(repeat variable)
  :group 'latex-babel)

(defvar latex-babel--async-jobs nil
  "The child processes of :async blocks that are still running.")

(defconst latex-babel--async-marker "\n@@latex-babel-async-value@@\n"
  "Line that the child prints just before the value it returns.")

(defun latex-babel-printable-p (value)
  "Return non-nil when VALUE can be printed and read back unchanged."
  (condition-case nil
      (let ((print-length nil) (print-level nil))
        (equal (car (read-from-string (prin1-to-string value))) value))
    (error nil)))

(defun latex-babel--async-script (form)
  "Return Lisp text to evaluate FORM in a child Emacs and print the value."
  (let ((print-length nil)
        (print-level nil)
        (print-escape-newlines nil)
        (vars (cl-remove-if-not
               (lambda (v) (and (boundp v) (latex-babel-printable-p (symbol-value v))))
               latex-babel-async-variables)))
    (mapconcat
     #'prin1-to-string
     (append
      (list `(setq load-path ',load-path))
      (mapcar (lambda (v) `(setq ,v ',(symbol-value v))) vars)
      (list `(require 'latex-babel)
            `(let ((value (condition-case err
                              (list 'ok ,form)
                            (error (list 'error (error-message-string err))))))
               (princ ,latex-babel--async-marker)
               (let ((print-length nil) (print-level nil))
                 (prin1 value)))))
     "\n")))

(defun latex-babel--async-value (buffer)
  "Return (ok VALUE) or (error MESSAGE) from the output in BUFFER."
  (with-current-buffer buffer
    (goto-char (point-min))
    (if (not (search-forward (string-trim latex-babel--async-marker) nil t))
        (list 'error "the child Emacs stopped without a value")
      (condition-case nil
          (car (read-from-string (buffer-substring-no-properties (point) (point-max))))
        (error (list 'error "the value of the block cannot be read back"))))))

(defun latex-babel--async-emacs-program ()
  "Return the Emacs program to run :async blocks with.
This is `latex-babel-async-emacs' when it is set, else the Emacs
that is running now."
  (or latex-babel-async-emacs
      (expand-file-name invocation-name invocation-directory)))

(defun latex-babel--async-error-tail (err)
  "Return the last 300 characters of buffer ERR, trimmed, or \"\"."
  (if (buffer-live-p err)
      (with-current-buffer err
        (string-trim (buffer-substring-no-properties
                      (max (point-min) (- (point-max) 300))
                      (point-max))))
    ""))

(defun latex-babel--async-outcome (proc out err)
  "Return the outcome of the finished child Emacs PROC.
The outcome is (ok VALUE) or (error MESSAGE).  OUT is the buffer
that holds the child's printed value and ERR the buffer that holds
its error output; the end of ERR is added to an error message,
unless the job was cancelled."
  (let* ((cancelled (process-get proc 'latex-babel-cancelled))
         (outcome (cond
                   (cancelled (list 'error "cancelled"))
                   ((eq (process-status proc) 'signal)
                    (list 'error "the child Emacs was stopped"))
                   (t (latex-babel--async-value out)))))
    (if (and (eq (car outcome) 'error) (not cancelled))
        (let ((tail (latex-babel--async-error-tail err)))
          (if (string-empty-p tail)
              outcome
            (list 'error (concat (cadr outcome) ": " tail))))
      outcome)))

(defun latex-babel--async-cleanup (script out err)
  "Delete the temporary SCRIPT file and kill buffers OUT and ERR.
The stderr pipe process of ERR is deleted too."
  (ignore-errors (delete-file script))
  (when (buffer-live-p out) (kill-buffer out))
  (let ((pipe (get-buffer-process err)))
    (when pipe (delete-process pipe)))
  (when (buffer-live-p err) (kill-buffer err)))

(defun latex-babel-async-start (form callback &optional directory)
  "Run FORM in a child Emacs and call CALLBACK with the outcome.
FORM is evaluated after `(require \\='latex-babel)', in DIRECTORY when it
is given.  CALLBACK gets two arguments: the symbol ok and FORM's
value, or the symbol error and a message.  It runs when the child
ends, in whatever buffer is current then.  Return the process."
  (let* ((script (make-temp-file "latex-babel-async" nil ".el"
                                 (latex-babel--async-script form)))
         (out (generate-new-buffer " *latex-babel-async*"))
         (err (generate-new-buffer " *latex-babel-async-errors*"))
         ;; A pipe of our own for stderr, with a sentinel that writes
         ;; nothing; the default sentinel would add a "Process ...
         ;; finished" line to the error text.
         (err-pipe (make-pipe-process :name "latex-babel-async-errors"
                                      :buffer err
                                      :coding 'utf-8
                                      :noquery t
                                      :sentinel #'ignore))
         (default-directory (or directory default-directory))
         (proc
          (make-process
           :name "latex-babel-async"
           :buffer out
           :stderr err-pipe
           :coding 'utf-8
           :noquery t
           :command (list (latex-babel--async-emacs-program)
                          "-Q" "--batch" "-l" script)
           :sentinel
           (lambda (p _event)
             (when (memq (process-status p) '(exit signal))
               (setq latex-babel--async-jobs (delq p latex-babel--async-jobs))
               (let ((outcome (latex-babel--async-outcome p out err)))
                 (unwind-protect
                     (funcall callback (car outcome) (cadr outcome))
                   (latex-babel--async-cleanup script out err))))))))
    (push proc latex-babel--async-jobs)
    proc))

;;;###autoload
(defun latex-babel-async-wait (&optional timeout)
  "Wait until every :async block has finished, or TIMEOUT seconds pass.
Return non-nil when none is running any more.  Batch scripts and
tests use this before they save or read the document."
  (let ((end (and timeout (+ (float-time) timeout))))
    (while (and latex-babel--async-jobs
                (or (null end) (< (float-time) end)))
      (accept-process-output nil 0.05))
    (null latex-babel--async-jobs)))

;;;###autoload
(defun latex-babel-async-cancel ()
  "Stop every :async block that is still running.
Their placeholders give way to the results they had before the run,
or are removed when there were none.  Return how many were stopped."
  (interactive)
  (let ((jobs (copy-sequence latex-babel--async-jobs)))
    (dolist (p jobs)
      (process-put p 'latex-babel-cancelled t)
      (when (process-live-p p) (kill-process p)))
    (latex-babel-async-wait 5)
    (message "latex-babel: stopped %d running block%s" (length jobs)
             (if (= (length jobs) 1) "" "s"))
    (length jobs)))

(provide 'latex-babel-async)
;;; latex-babel-async.el ends here
