;;; latex-babel-call.el --- Find %#+CALL lines in LaTeX buffers -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Blaine Mooers

;; Author: Blaine Mooers <blaine-mooers@ou.edu>
;; URL: https://github.com/MooersLab/latex-babel-el

;; This file is not part of GNU Emacs.
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; A %#+CALL: line runs a named source block again with other
;; arguments, like Org's #+CALL: line.  It works like a recipe card
;; that says "make the soup from page 12, but with twice the salt":
;;
;;   %#+CALL: square(x=4)
;;
;; Press C-c C-c on the line.  latex-babel runs the block named
;; square with x set to 4 and writes the results below the line:
;;
;;   %#+CALL: square(x=4)
;;   %#+RESULTS: square(x=4)
;;   \begin{lbresults}
;;   16
;;   \end{lbresults}
;;
;; The full syntax is the same as Org's:
;;
;;   %#+CALL: NAME[INSIDE-HEADER](ARGUMENTS) END-HEADER
;;
;; INSIDE-HEADER and END-HEADER are header arguments, such as
;; :results raw, and ARGUMENTS are NAME=VALUE pairs or plain values
;; that fill the block's :var arguments in order.  The parentheses may
;; be left out when there are no arguments.
;;
;; This file finds and reads CALL lines.  The command that runs them,
;; `latex-babel-execute-call-line', lives in latex-babel-exec.el.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'ob-core)
(require 'ob-ref)
(require 'latex-babel-parse)

(defconst latex-babel-call-line-regexp
  "^[ \t]*%#\\+call:[ \t]*\\(.*?\\)[ \t]*$"
  "Regexp for a %#+CALL: comment line.  Group 1 is the call text.
Match it with `case-fold-search' on, so %#+call: works too.")

(cl-defstruct (latex-babel-call (:constructor latex-babel-call--create)
                                (:copier nil))
  "A %#+CALL: line found in a LaTeX buffer."
  begin       ; start of the line
  end         ; end of the line
  name        ; name of the block to run
  inside      ; header arguments in [...] after the name, or nil
  args        ; text between the parentheses, or nil
  end-header) ; header arguments after the parentheses, or nil

(defvar latex-babel-call--syntax-table
  (let ((table (make-syntax-table)))
    (modify-syntax-entry ?\( "()" table)
    (modify-syntax-entry ?\) ")(" table)
    (modify-syntax-entry ?\[ "(]" table)
    (modify-syntax-entry ?\] ")[" table)
    (modify-syntax-entry ?\" "\"" table)
    (modify-syntax-entry ?\\ "\\" table)
    table)
  "Syntax table that matches parentheses, brackets and strings in a call.")

(defun latex-babel-parse-call-text (text)
  "Split the call TEXT, such as \"name[:x 1](a=2) :results raw\".
Return (NAME INSIDE ARGS END-HEADER), where the last three may be
nil, or nil when TEXT does not start with a name or its brackets
are not balanced."
  (with-temp-buffer
    (set-syntax-table latex-babel-call--syntax-table)
    (insert text)
    (goto-char (point-min))
    (skip-chars-forward " \t")
    (let ((start (point))
          name inside args)
      (skip-chars-forward "^[( \t")
      (setq name (buffer-substring-no-properties start (point)))
      (condition-case nil
          (progn
            (when (eq (char-after) ?\[)
              (let ((open (point)))
                (forward-sexp 1)
                (setq inside (buffer-substring-no-properties (1+ open) (1- (point))))))
            (skip-chars-forward " \t")
            (when (eq (char-after) ?\()
              (let ((open (point)))
                (forward-sexp 1)
                (setq args (buffer-substring-no-properties (1+ open) (1- (point))))))
            (unless (string-empty-p name)
              (let ((rest (string-trim (buffer-substring-no-properties (point) (point-max)))))
                (list name
                      (and inside (not (string-blank-p inside)) (string-trim inside))
                      (and args (not (string-blank-p args)) (string-trim args))
                      (and (not (string-empty-p rest)) rest)))))
        (scan-error nil)))))

(defun latex-babel--call-at-line ()
  "Return the CALL line that point is on as a `latex-babel-call', or nil."
  (save-excursion
    (save-match-data
      (beginning-of-line)
      (let ((case-fold-search t))
        (when (looking-at latex-babel-call-line-regexp)
          (let ((parts (latex-babel-parse-call-text (match-string-no-properties 1))))
            (when parts
              (latex-babel-call--create
               :begin (line-beginning-position)
               :end (line-end-position)
               :name (nth 0 parts)
               :inside (nth 1 parts)
               :args (nth 2 parts)
               :end-header (nth 3 parts)))))))))

(defun latex-babel-call-at-point ()
  "Return the %#+CALL: line at point as a `latex-babel-call', or nil."
  (latex-babel--call-at-line))

(defun latex-babel-call-lines ()
  "Return every %#+CALL: line in the buffer, from top to bottom."
  (let ((case-fold-search t)
        calls)
    (save-excursion
      (goto-char (point-min))
      (while (re-search-forward latex-babel-call-line-regexp nil t)
        (let ((call (latex-babel--call-at-line)))
          (when call (push call calls)))
        (forward-line 1)))
    (nreverse calls)))

(defun latex-babel-call-string (call)
  "Return the name of CALL's results, such as \"square(x=4)\".
Org names the results of a call this way, so each call keeps its own
results even when two calls run the same block."
  (concat (latex-babel-call-name call)
          "(" (or (latex-babel-call-args call) "") ")"))

(defun latex-babel-call-extra-params (call)
  "Return the header arguments to add to the block named in CALL.
They are, from weakest to strongest, the inside header, the
arguments as :var entries, and the end header, as in Org."
  (append (and (latex-babel-call-inside call)
               (org-babel-parse-header-arguments (latex-babel-call-inside call)))
          (and (latex-babel-call-args call)
               (mapcar (lambda (a) (cons :var (string-trim a)))
                       (org-babel-ref-split-args (latex-babel-call-args call))))
          (and (latex-babel-call-end-header call)
               (org-babel-parse-header-arguments (latex-babel-call-end-header call)))))

(defun latex-babel-call-to-block (call)
  "Return a `latex-babel-block' that stands for CALL's line.
Its name is the call string, so its results get their own
%#+RESULTS: line right below the CALL line."
  (latex-babel-block--create
   :lang nil
   :body ""
   :header-string ""
   :name (latex-babel-call-string call)
   :env "call"
   :header-begin (latex-babel-call-begin call)
   :begin (latex-babel-call-begin call)
   :end (latex-babel-call-end call)
   :body-begin (latex-babel-call-begin call)
   :body-end (latex-babel-call-end call)))

(defun latex-babel-map-executables-editing (block-fn call-fn)
  "Call BLOCK-FN on each source block and CALL-FN on each CALL line.
Both are visited together in buffer order, from top to bottom, so a
CALL line sees the results of the blocks above it, as in Org.  The
functions may change the buffer: a marker is placed at every item
first, and each item is read again from its marker just before its
function sees it."
  (let* ((items (sort (append
                       (latex-babel-map-src-blocks
                        (lambda (block)
                          (cons 'block (copy-marker (latex-babel-block-begin block)))))
                       (mapcar (lambda (call)
                                 (cons 'call (copy-marker (latex-babel-call-begin call))))
                               (latex-babel-call-lines)))
                      (lambda (a b) (< (cdr a) (cdr b))))))
    (unwind-protect
        (dolist (item items)
          (save-excursion
            (goto-char (cdr item))
            (pcase (car item)
              ('block
               (let ((block (save-excursion
                              (end-of-line)
                              (latex-babel-block-at-point))))
                 (when (and block (= (latex-babel-block-begin block) (cdr item)))
                   (funcall block-fn block))))
              ('call
               (let ((call (latex-babel--call-at-line)))
                 (when call (funcall call-fn call)))))))
      (dolist (item items) (set-marker (cdr item) nil)))))

(defun latex-babel-map-src-blocks-editing (fn)
  "Call FN with each source block in the buffer, letting FN change the buffer.
Blocks are visited from top to bottom, and the list of FN's values is
returned.  Use this instead of `latex-babel-map-src-blocks' when FN
inserts or removes text, for example by writing results.  This is
`latex-babel-map-executables-editing' with CALL lines left out, so
the package has one marker-based walker."
  (let (values)
    (latex-babel-map-executables-editing
     (lambda (block) (push (funcall fn block) values))
     #'ignore)
    (nreverse values)))

(provide 'latex-babel-call)
;;; latex-babel-call.el ends here
