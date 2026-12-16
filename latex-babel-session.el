;;; latex-babel-session.el --- Session commands for LaTeX source blocks -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Blaine Mooers

;; Author: Blaine Mooers <blaine-mooers@ou.edu>
;; URL: https://github.com/MooersLab/latex-babel-el

;; This file is not part of GNU Emacs.
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; A block with :session NAME runs in a long-lived interpreter, like a
;; notebook kernel that keeps its variables between cells.  Running
;; such a block needs nothing from this file: the org-babel backend
;; starts the session itself.  This file holds the commands that work
;; on the session directly: show its buffer (C-c , z), with the
;; block's :var values loaded first when asked, and send a block's
;; code to it without writing results (C-c , l).
;;
;; A session starts in the same folder as a block run, see
;; `latex-babel-run-directory', whichever command starts it.

;;; Code:

(require 'ob-core)
(require 'latex-babel-parse)
(require 'latex-babel-project)
(require 'latex-babel-exec)

(defvar org-babel-prompt-command)
(defvar org-babel-shell-set-prompt-commands)

(defun latex-babel--session-params (block)
  "Return the processed parameters of BLOCK, checking that it has a session."
  (let* ((params (latex-babel-prepare-params block nil))
         (session (cdr (assq :session params))))
    (when (or (null session) (equal session "none"))
      (user-error "This block does not use a session; add :session NAME"))
    params))

(defun latex-babel--initiate-session (lang params &optional prep)
  "Start or find the session for LANG described by PARAMS.
With PREP, first load the :var values into the session.  Return the
session buffer.  Shell languages share ob-shell's session function."
  (let* ((session (cdr (assq :session params)))
         ;; The same folder that a block run uses, so a session starts
         ;; there whichever command starts it.
         (default-directory (latex-babel-run-directory params))
         (init (intern (format "org-babel-%s-initiate-session" lang)))
         (shell-p (and (not (fboundp init))
                       (member lang latex-babel-shell-names)))
         (init (if shell-p 'org-babel-sh-initiate-session init))
         (prep-cmd (intern (concat "org-babel-prep-session:" lang))))
    (unless (fboundp init)
      (user-error "The %s backend has no session support" lang))
    (when prep
      (unless (fboundp prep-cmd)
        (user-error "The %s backend cannot load variables into a session" lang))
      (funcall prep-cmd session params))
    (if (not shell-p)
        (funcall init session params)
      ;; ob-shell sets these two variables inside org-babel-execute:LANG,
      ;; so they must be set here too when a session starts on its own.
      (let ((shell-file-name (if (equal lang "shell") shell-file-name lang))
            (org-babel-prompt-command
             (and (boundp 'org-babel-shell-set-prompt-commands)
                  (or (cdr (assoc lang org-babel-shell-set-prompt-commands))
                      (alist-get t org-babel-shell-set-prompt-commands)))))
        (funcall init session params)))))

;;;###autoload
(defun latex-babel-switch-to-session (&optional prep)
  "Show the session buffer of the source block at point.
Start the session when it is not running.  With PREP, or a prefix
argument, first load the block's :var values into the session."
  (interactive "P")
  (let* ((block (latex-babel-block-at-point-or-error))
         (lang (latex-babel-block-lang block))
         (_ (latex-babel-executor lang))
         (params (latex-babel--session-params block))
         (buf (latex-babel--initiate-session lang params prep)))
    (unless (buffer-live-p (and buf (get-buffer buf)))
      (user-error "The %s backend did not return a session buffer" lang))
    (pop-to-buffer buf)))

;;;###autoload
(defun latex-babel-load-in-session ()
  "Send the body of the source block at point to its session.
The code runs in the session buffer and no results are inserted."
  (interactive)
  (latex-babel-with-lookup-cache
   (let* ((block (latex-babel-block-at-point-or-error))
          (lang (latex-babel-block-lang block))
          (_ (latex-babel-executor lang))
          (params (latex-babel--session-params block))
          (cmd (intern (concat "org-babel-load-session:" lang))))
     (unless (fboundp cmd)
       (user-error "The %s backend cannot load code into a session" lang))
     (latex-babel-check-eval block params)
     (let ((buf (funcall cmd (cdr (assq :session params))
                         (latex-babel-block-expanded-body block params :eval)
                         params)))
       (when (and buf (get-buffer buf))
         (display-buffer buf))))))

(provide 'latex-babel-session)
;;; latex-babel-session.el ends here
