;;; latex-babel-noweb.el --- Expand noweb references in LaTeX source blocks -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Blaine Mooers

;; Author: Blaine Mooers <blaine-mooers@ou.edu>
;; URL: https://github.com/MooersLab/latex-babel-el

;; This file is not part of GNU Emacs.
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Noweb references let one block include the code of another, the way
;; a recipe can say "add the sauce from page 12".  With :noweb yes, a
;; line such as
;;
;;   <<load-data>>
;;
;; is replaced by the body of the block named load-data, or by the
;; bodies of all blocks that have :noweb-ref load-data, joined in
;; buffer order.  <<load-data()>> runs the block instead and inserts
;; its result.  Text in front of the reference on the same line is
;; repeated on every inserted line, so a reference inside a comment
;; or an indented region keeps its shape.  The delimiters are Org's
;; `org-babel-noweb-wrap-start' and `org-babel-noweb-wrap-end'.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'ob-core)
(require 'ob-ref)
(require 'latex-babel-parse)
(require 'latex-babel-project)

(declare-function latex-babel-evaluate-block "latex-babel-exec" (block &optional extra-params))
(declare-function latex-babel-value-to-string "latex-babel-results" (value))

(defvar latex-babel--noweb-stack nil
  "Names of the noweb references being expanded, to catch cycles.")

(defun latex-babel--block-params-raw (block)
  "Return the unprocessed header arguments of BLOCK, file defaults included."
  (let ((lang (latex-babel-block-lang block)))
    (org-babel-merge-params
     org-babel-default-header-args
     (let ((sym (intern (concat "org-babel-default-header-args:" (or lang "")))))
       (and lang (boundp sym) (eval sym t)))
     (org-babel-parse-header-arguments (latex-babel-buffer-header-args))
     (and lang (org-babel-parse-header-arguments (latex-babel-buffer-header-args lang)))
     (org-babel-parse-header-arguments (latex-babel-block-header-string block)))))

(defun latex-babel-noweb-blocks (name)
  "Return the blocks that the noweb reference NAME stands for.
A block named NAME wins.  Otherwise return every block whose
:noweb-ref is NAME, in buffer order."
  (let (named by-ref)
    (latex-babel-map-src-blocks
     (lambda (block)
       (cond
        ((equal (latex-babel-block-name block) name)
         (unless named (setq named block)))
        ((equal (cdr (assq :noweb-ref (latex-babel--block-params-raw block))) name)
         (push block by-ref)))))
    (if named (list named) (nreverse by-ref))))

(defun latex-babel--noweb-body (block context)
  "Return the body of BLOCK with its own references expanded for CONTEXT.
References inside BLOCK are expanded when BLOCK's own :noweb allows
it in CONTEXT."
  (let ((params (latex-babel--block-params-raw block)))
    (if (org-babel-noweb-p params context)
        (latex-babel-expand-noweb (latex-babel-block-body block) context)
      (latex-babel-block-body block))))

(defun latex-babel--noweb-call-args (args)
  "Return the :var parameters for the call arguments ARGS, or nil."
  (and args (not (string-empty-p (string-trim args)))
       (mapcar (lambda (a) (cons :var (string-trim a)))
               (org-babel-ref-split-args args))))

(defun latex-babel--noweb-named-text (name call args context)
  "Return the text of the block called NAME in the current buffer, or nil.
With CALL, run the block with ARGS and return its value as text;
otherwise return its body expanded for CONTEXT."
  (let ((block (cl-find name (latex-babel-map-src-blocks #'identity)
                        :key #'latex-babel-block-name :test #'equal)))
    (when block
      (if call
          (latex-babel-value-to-string
           (latex-babel-evaluate-block block (latex-babel--noweb-call-args args)))
        (latex-babel--noweb-body block context)))))

(defun latex-babel--noweb-ref-parts (name call args context)
  "Return the texts of the blocks with :noweb-ref NAME in the current buffer.
Return (SEP . TEXTS), or nil when there are none.  CALL, ARGS and
CONTEXT are as in `latex-babel--noweb-named-text'."
  (let (blocks)
    (latex-babel-map-src-blocks
     (lambda (block)
       (when (equal (cdr (assq :noweb-ref (latex-babel--block-params-raw block))) name)
         (push block blocks))))
    (when blocks
      (setq blocks (nreverse blocks))
      (cons (cdr (assq :noweb-sep (latex-babel--block-params-raw (car blocks))))
            (if call
                (list (latex-babel-value-to-string
                       (latex-babel-evaluate-block (car blocks)
                                                   (latex-babel--noweb-call-args args))))
              (mapcar (lambda (b) (latex-babel--noweb-body b context)) blocks))))))

(defun latex-babel--noweb-replacement (ref context)
  "Return the code that the noweb reference REF stands for in CONTEXT.
A block named REF wins; the current file is searched first, then the
other files of the document.  Otherwise the blocks whose :noweb-ref
is REF are joined, from every file of the document in reading order."
  (let* ((call (string-match "\\`\\([^()]+\\)(\\(.*\\))\\'" ref))
         (name (string-trim (if call (match-string 1 ref) ref)))
         (args (and call (match-string 2 ref))))
    (when (member name latex-babel--noweb-stack)
      (user-error "Circular noweb reference: %s"
                  (string-join (reverse (cons name latex-babel--noweb-stack)) " -> ")))
    (let ((latex-babel--noweb-stack (cons name latex-babel--noweb-stack)))
      (or (latex-babel-project-find
           (lambda () (latex-babel--noweb-named-text name call args context)))
          (let ((parts (delq nil (latex-babel-project-map
                                  (lambda ()
                                    (latex-babel--noweb-ref-parts name call args context))))))
            (when parts
              (if call
                  (cadr (car parts))
                (mapconcat #'identity
                           (apply #'append (mapcar #'cdr parts))
                           (or (car (car parts)) "\n")))))
          (user-error "No block named %s and no block with :noweb-ref %s" name name)))))

(defun latex-babel-expand-noweb (body &optional context)
  "Return BODY with every noweb reference replaced, for CONTEXT.
CONTEXT is :eval, :tangle or :export and decides, for the blocks
that are pulled in, whether their own references expand too."
  (let ((re (org-babel-noweb-wrap))
        (context (or context :eval))
        (source (current-buffer)))
    (with-temp-buffer
      (insert body)
      (goto-char (point-min))
      (while (re-search-forward re nil t)
        (let* ((ref (match-string-no-properties 1))
               (beg (match-beginning 0))
               (end (match-end 0))
               (prefix (buffer-substring-no-properties (line-beginning-position) beg))
               (text (with-current-buffer source
                       (latex-babel--noweb-replacement ref context)))
               ;; Repeat the text before the reference on each new line.
               (lines (split-string text "\n")))
          (delete-region beg end)
          (goto-char beg)
          (insert (mapconcat #'identity
                             (cons (car lines)
                                   (mapcar (lambda (l) (concat prefix l)) (cdr lines)))
                             "\n"))))
      (buffer-string))))

(defun latex-babel-block-expanded-body (block params context)
  "Return the body of BLOCK, noweb-expanded when PARAMS allow it in CONTEXT."
  (if (org-babel-noweb-p params context)
      (latex-babel-expand-noweb (latex-babel-block-body block) context)
    (latex-babel-block-body block)))

(provide 'latex-babel-noweb)
;;; latex-babel-noweb.el ends here
