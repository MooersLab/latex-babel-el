;;; latex-babel-tools.el --- Navigation, checks and templates for blocks -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Blaine Mooers

;; Author: Blaine Mooers <blaine-mooers@ou.edu>
;; URL: https://github.com/MooersLab/latex-babel-el

;; This file is not part of GNU Emacs.
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Conveniences for working with blocks, as Org's C-c C-v commands
;; offer for Org files.  If the core of latex-babel is the kitchen,
;; these are the labels on the drawers:
;;
;;   `latex-babel-goto-named-src-block'   jump to a block by name
;;   `latex-babel-mark-block'             mark the code of the block
;;   `latex-babel-demarcate-block'        split a block in two at point
;;   `latex-babel-view-src-block-info'    show what a block will run with
;;   `latex-babel-check-src-block'        look for unknown header arguments
;;   `latex-babel-insert-header-arg'      add a header argument by name
;;   `latex-babel-insert-src-block'       insert an empty block
;;   `latex-babel-completion-at-point'    complete header arguments

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'ob-core)
(require 'latex-babel-parse)
(require 'latex-babel-project)
(require 'latex-babel-exec)

(defvar org-babel-load-languages)

;;; Known header arguments

(defconst latex-babel-extra-header-args
  '((lang) (caption) (label) (placement) (width) (graphics-options) (align) (async))
  "Header arguments that latex-babel reads in addition to Org's.
The entries have the shape of `org-babel-common-header-args-w-values'.")

(defun latex-babel--lang-header-args (lang)
  "Return the language-specific header arguments of LANG, or nil."
  (when lang
    (let ((sym (intern (concat "org-babel-header-args:" lang))))
      (and (boundp sym) (symbol-value sym)))))

(defun latex-babel-known-header-args (&optional lang)
  "Return the header arguments that a block in LANG may use.
Each entry is (NAME . VALUES) as in
`org-babel-common-header-args-w-values', where NAME is a symbol
without the colon.  The list holds Org's common header arguments,
those of LANG's backend, and `latex-babel-extra-header-args'."
  (when lang (ignore-errors (latex-babel-executor lang)))
  (append org-babel-common-header-args-w-values
          (latex-babel--lang-header-args lang)
          latex-babel-extra-header-args))

(defun latex-babel--header-arg-values (name lang)
  "Return the allowed words of header argument NAME for LANG, or nil.
NAME is a symbol without the colon.  The result is a flat list of
strings; nil means that any value is allowed."
  (let ((values (cdr (assq name (latex-babel-known-header-args lang)))))
    (when (consp values)
      (delete-dups
       (mapcar #'symbol-name
               (cl-remove-if-not #'symbolp (flatten-tree values)))))))

;;; Navigation

;;;###autoload
(defun latex-babel-next-src-block (&optional n)
  "Move point to the start of the Nth next source block."
  (interactive "p")
  (let ((case-fold-search nil))
    (end-of-line)
    (unless (re-search-forward (latex-babel-begin-regexp) nil t (or n 1))
      (beginning-of-line)
      (user-error "No further source blocks"))
    (beginning-of-line)))

;;;###autoload
(defun latex-babel-previous-src-block (&optional n)
  "Move point to the start of the Nth previous source block."
  (interactive "p")
  (let ((case-fold-search nil))
    (beginning-of-line)
    (unless (re-search-backward (latex-babel-begin-regexp) nil t (or n 1))
      (user-error "No earlier source blocks"))))

(defun latex-babel--named-blocks-here ()
  "Return (NAME . POSITION) for each named block in the current buffer."
  (delq nil (latex-babel-map-src-blocks
             (lambda (block)
               (let ((name (latex-babel-block-name block)))
                 (and name (cons name (latex-babel-block-begin block))))))))

(defun latex-babel-named-block-locations ()
  "Return (NAME FILE POSITION) for each named block of the document.
FILE is nil for a block in the current buffer.  In a document of
several files, the other files are read too."
  (let ((buf (current-buffer)))
    (apply #'append
           (latex-babel-project-map
            (lambda ()
              (let ((file (and (not (eq (current-buffer) buf))
                               (latex-babel-current-file))))
                (mapcar (lambda (entry) (list (car entry) file (cdr entry)))
                        (latex-babel--named-blocks-here))))))))

;;;###autoload
(defun latex-babel-goto-named-src-block (name)
  "Move point to the source block called NAME.
Interactively, complete over the names of every block in the
document; a block in another file of the document opens that file.
The old position is pushed on the mark ring, so \\[pop-to-mark-command]
goes back."
  (interactive
   (let ((names (mapcar #'car (latex-babel-with-lookup-cache
                               (latex-babel-named-block-locations)))))
     (unless names (user-error "No named blocks in this document"))
     (list (completing-read "Go to block: " names nil t))))
  (let ((loc (or (assoc name (latex-babel-with-lookup-cache
                              (latex-babel-named-block-locations)))
                 (user-error "No block named %s" name))))
    (push-mark)
    (when (nth 1 loc)
      (pop-to-buffer (find-file-noselect (nth 1 loc))))
    (goto-char (if (nth 1 loc)
                   (cdr (assoc name (latex-babel--named-blocks-here)))
                 (nth 2 loc)))))

;;;###autoload
(defun latex-babel-mark-block ()
  "Mark the code of the source block at point, as `org-babel-mark-block' does.
Point goes to the start of the code and the mark to its end."
  (interactive)
  (let ((block (latex-babel-block-at-point-or-error)))
    (push-mark (latex-babel-block-body-end block) nil t)
    (goto-char (latex-babel-block-body-begin block))))

;;;###autoload
(defun latex-babel-demarcate-block ()
  "Split the source block at point into two blocks at the current line.
The code above the line stays in the first block and the rest goes
into a second block with the same \\begin line and the same
%#+header: lines, but no name, as Org's `org-babel-demarcate-block'
does.  Outside a block, insert an empty block with
`latex-babel-insert-src-block'."
  (interactive)
  (let ((block (latex-babel-block-at-point)))
    (if (null block)
        (call-interactively #'latex-babel-insert-src-block)
      (let ((pos (line-beginning-position)))
        (unless (and (> pos (latex-babel-block-body-begin block))
                     (<= pos (latex-babel-block-body-end block)))
          (user-error "Put point on a line of code below the first one"))
        (let* ((begin-line (buffer-substring-no-properties
                            (latex-babel-block-begin block)
                            (save-excursion (goto-char (latex-babel-block-begin block))
                                            (line-end-position))))
               (env (latex-babel-block-env block))
               (headers (save-excursion
                          (let (lines)
                            (goto-char (latex-babel-block-header-begin block))
                            (while (< (point) (latex-babel-block-begin block))
                              (when (looking-at latex-babel-header-line-start-regexp)
                                (push (buffer-substring-no-properties
                                       (point) (line-end-position))
                                      lines))
                              (forward-line 1))
                            (nreverse lines)))))
          (goto-char pos)
          (insert "\\end{" env "}\n\n"
                  (mapconcat (lambda (h) (concat h "\n")) headers "")
                  begin-line "\n")
          (forward-line -1))))))

;;; Information and checks

(defun latex-babel--block-own-params (block)
  "Return the header arguments written on BLOCK itself, as an alist."
  (org-babel-parse-header-arguments (or (latex-babel-block-header-string block) "")))

(defun latex-babel-check-block-params (block)
  "Return a list of problems with the header arguments of BLOCK.
Each problem is a string.  An empty list means none were found.
Look for header arguments that neither Org nor the block's language
backend nor latex-babel knows, for :results and :exports words that
are not allowed, and for a language without a backend."
  (let* ((lang (latex-babel-block-lang block))
         (known (latex-babel-known-header-args lang))
         (problems nil))
    (cond
     ((null lang)
      (push "The block has no language; add :lang LANG" problems))
     ((not (ignore-errors (latex-babel-executor lang)))
      (push (format "No org-babel backend for %s" lang) problems)))
    (dolist (pair (latex-babel--block-own-params block))
      (let ((name (intern (substring (symbol-name (car pair)) 1))))
        (cond
         ((not (assq name known))
          (push (format "Unknown header argument :%s" name) problems))
         ((memq name '(results exports))
          (let ((allowed (latex-babel--header-arg-values name lang)))
            (dolist (word (split-string (format "%s" (or (cdr pair) ""))))
              (unless (member word allowed)
                (push (format "Unknown value %s for :%s" word name) problems))))))))
    (nreverse problems)))

;;;###autoload
(defun latex-babel-check-src-block ()
  "Check the header arguments of the source block at point.
Report misspelled or unknown header arguments, unknown :results and
:exports words, and a missing language backend, as Org's
`org-babel-check-src-block' does.  Return the list of problems."
  (interactive)
  (let* ((block (latex-babel-block-at-point-or-error))
         (problems (latex-babel-check-block-params block)))
    (if problems
        (message "latex-babel: %s" (string-join problems "; "))
      (message "latex-babel: no problems found"))
    problems))

(defun latex-babel-src-block-info-string (block)
  "Return a description of BLOCK and its header arguments.
:var values are shown as written, without running anything."
  (let ((raw (sort (copy-sequence (latex-babel-block-raw-params block))
                   (lambda (a b) (string< (symbol-name (car a)) (symbol-name (car b))))))
        (problems (latex-babel-check-block-params block)))
    (string-join
     (append
      (list (format "Name:        %s" (or (latex-babel-block-name block) "(none)"))
            (format "Language:    %s" (or (latex-babel-block-lang block) "(unknown)"))
            (format "Environment: %s" (latex-babel-block-env block))
            (format "Lines:       %d to %d"
                    (line-number-at-pos (latex-babel-block-begin block))
                    (line-number-at-pos (latex-babel-block-end block)))
            (format "Results:     %s"
                    (if (latex-babel-result-region block) "present" "none"))
            ""
            "Header arguments (Org defaults, %#+PROPERTY lines and the block's own):")
      (mapcar (lambda (pair)
                (format "  %-14s %s" (car pair)
                        (let ((v (cdr pair))) (if (stringp v) v (prin1-to-string v)))))
              raw)
      (list "")
      (if problems
          (cons "Problems:" (mapcar (lambda (p) (concat "  " p)) problems))
        (list "Problems:    none found")))
     "\n")))

;;;###autoload
(defun latex-babel-view-src-block-info ()
  "Show the name, language, place and header arguments of the block at point.
This is the latex-babel form of Org's `org-babel-view-src-block-info'.
The list of header arguments includes the ones that come from Org's
defaults and from %#+PROPERTY lines, and any problems that
`latex-babel-check-src-block' finds."
  (interactive)
  (let* ((block (latex-babel-block-at-point-or-error))
         (text (latex-babel-with-lookup-cache
                (latex-babel-src-block-info-string block))))
    (with-help-window "*latex-babel block info*"
      (princ text))
    text))

;;; Completion and templates

(defun latex-babel--header-context ()
  "Return the language when point is on a header-argument line.
That is a %#+header: line, whose block gives the language, or a
%#+PROPERTY: header-args line.  Return the symbol `none' on such a
line when no language is known, and nil elsewhere."
  (save-excursion
    (let ((case-fold-search t))
      (beginning-of-line)
      (cond
       ((looking-at latex-babel-header-line-start-regexp)
        (let ((block (latex-babel-block-at-point)))
          (or (and block (latex-babel-block-lang block)) 'none)))
       ((looking-at latex-babel-property-start-regexp)
        (or (and (match-string 1) (latex-babel-normalize-language (match-string 1)))
            'none))
       ((looking-at latex-babel-call-line-regexp) 'none)))))

;;;###autoload
(defun latex-babel-completion-at-point ()
  "Complete header argument names and values on %#+header: lines.
After a colon, offer the header arguments that the block's language
may use.  After a header argument with a fixed set of values, such
as :results or :exports, offer those values.  This function goes on
`completion-at-point-functions' in `latex-babel-mode'."
  (let ((ctx (latex-babel--header-context)))
    (when ctx
      (let* ((lang (and (stringp ctx) ctx))
             (end (point))
             (beg (save-excursion (skip-chars-backward "^ \t\n") (point)))
             (word (buffer-substring-no-properties beg end)))
        (if (string-prefix-p ":" word)
            (list beg end
                  (mapcar (lambda (e) (concat ":" (symbol-name (car e))))
                          (latex-babel-known-header-args lang))
                  :exclusive 'no)
          (let ((name (save-excursion
                        (goto-char beg)
                        (and (re-search-backward ":\\([a-z-]+\\)[ \t]+[^:\n]*\\=" (line-beginning-position) t)
                             (intern (match-string 1))))))
            (when name
              (let ((values (latex-babel--header-arg-values name lang)))
                (when values
                  (list beg end values :exclusive 'no))))))))))

;;;###autoload
(defun latex-babel-insert-header-arg (name value)
  "Add the header argument NAME with VALUE to the source block at point.
Interactively, complete NAME from the header arguments the block's
language may use, and VALUE from its allowed words when it has a
fixed set.  The argument goes on a new %#+header: line just above the
\\begin line, as Org's `org-babel-insert-header-arg' adds it to the
block."
  (interactive
   (let* ((block (latex-babel-block-at-point-or-error))
          (lang (latex-babel-block-lang block))
          (name (completing-read "Header argument: "
                                 (mapcar (lambda (e) (symbol-name (car e)))
                                         (latex-babel-known-header-args lang))))
          (values (latex-babel--header-arg-values (intern name) lang))
          (value (if values
                     (completing-read (format ":%s " name) values)
                   (read-string (format ":%s " name)))))
     (list name value)))
  (let ((block (latex-babel-block-at-point-or-error)))
    (save-excursion
      (goto-char (latex-babel-block-begin block))
      (insert "%#+header: :" (string-remove-prefix ":" name)
              (if (string-empty-p value) "" (concat " " value))
              "\n"))))

(defcustom latex-babel-template-environment "minted"
  "Environment that `latex-babel-insert-src-block' uses for a new block.
It must be one of `latex-babel-src-environments'."
  :type 'string
  :group 'latex-babel)

(defun latex-babel--languages ()
  "Return the language names to offer for a new block."
  (delete-dups
   (append (mapcar (lambda (e) (symbol-name (car e))) org-babel-load-languages)
           '("python" "R" "sh" "bash" "emacs-lisp" "julia" "C" "latex" "sql"))))

;;;###autoload
(defun latex-babel-insert-src-block (lang &optional name env)
  "Insert an empty source block in LANG at point and put point inside it.
NAME, when not empty, goes on a %#+name: line.  ENV is the
environment, by default `latex-babel-template-environment'.  The
language is written the way ENV expects: as the argument of minted
and lbsrc, as language= for lstlisting, and as a :lang header for
Verbatim.  This is the latex-babel form of Org's <s TAB template."
  (interactive
   (list (completing-read "Language: " (latex-babel--languages))
         (read-string "Name (empty for none): ")))
  (let* ((env (or env latex-babel-template-environment))
         (method (cdr (assoc env latex-babel-src-environments))))
    (unless (assoc env latex-babel-src-environments)
      (user-error "%s is not in latex-babel-src-environments" env))
    (unless (bolp) (insert "\n"))
    (when (and name (not (string-empty-p name)))
      (insert "%#+name: " name "\n"))
    (when (null method)
      (insert "%#+header: :lang " lang "\n"))
    (insert "\\begin{" env "}"
            (pcase method
              ('argument (concat "{" lang "}"))
              ('language-option (concat "[language=" lang "]"))
              (_ ""))
            "\n")
    (save-excursion (insert "\n\\end{" env "}\n"))))

(provide 'latex-babel-tools)
;;; latex-babel-tools.el ends here
