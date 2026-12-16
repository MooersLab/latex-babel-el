;;; latex-babel-ref.el --- Resolve :var references in LaTeX buffers -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Blaine Mooers

;; Author: Blaine Mooers <blaine-mooers@ou.edu>
;; URL: https://github.com/MooersLab/latex-babel-el

;; This file is not part of GNU Emacs.
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; A header argument such as :var data=measurements tells a block to
;; read a value from somewhere else in the document.  Org looks up the
;; name with Org-only functions, so this file does the lookup in the
;; LaTeX buffer instead and hands Org a finished (NAME . VALUE) pair.
;;
;; A name can point to:
;;
;;   - a source block:      the block runs and its value is used;
;;   - a tabular:           its rows are read into a list of lists;
;;   - a results region:    %#+RESULTS: name, when the block that made it
;;                          is gone or is not a source block.
;;
;; As in Org, a reference can pass arguments, data=block(n=3), and
;; can pick rows and columns with an index, data=table[1:3,0].
;;
;; A :post reference such as round(x=*this*) goes through the same
;; machinery; *this* stands for the result that is being post-processed.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'ob-core)
(require 'ob-ref)
(require 'latex-babel-parse)
(require 'latex-babel-project)
(require 'latex-babel-lob)

;; A reference to a block runs it, and running lives in
;; latex-babel-exec.el, which loads this file.  The one call back is
;; declared here instead of required, so the load order stays one way.
(declare-function latex-babel-evaluate-block "latex-babel-exec" (block &optional extra-params))

(defvar latex-babel--ref-stack nil
  "Names of the references being resolved, to catch cycles.")

;;; Reading a tabular

(defun latex-babel--strip-cell (cell)
  "Remove LaTeX markup that commonly wraps a table CELL."
  (let ((s (string-trim cell)))
    (while (string-match "\\`\\\\\\(?:textbf\\|textit\\|emph\\|mathrm\\|text\\){\\(.*\\)}\\'" s)
      (setq s (string-trim (match-string 1 s))))
    (when (string-match "\\`\\$\\(.*\\)\\$\\'" s)
      (setq s (string-trim (match-string 1 s))))
    (replace-regexp-in-string "\\\\\\([&%$#_{}]\\)" "\\1" s)))

(defun latex-babel-parse-tabular (text)
  "Turn the body TEXT of a tabular into a list of rows.
Rules such as \\toprule, \\midrule, \\hline and \\bottomrule are
dropped, except that a rule right after the first row becomes the
symbol `hline', which marks that row as the header, as in Org.
Numbers in cells become Lisp numbers."
  (let* ((clean (replace-regexp-in-string "\\(?:^\\|[^\\\\]\\)\\(%.*\\)$" "" text nil nil 1))
         (chunks (split-string clean "\\\\\\\\\\(?:\\[[^]]*\\]\\)?"))
         rows)
    (dolist (chunk chunks)
      (let* ((rule-re "\\\\\\(?:toprule\\|midrule\\|bottomrule\\|hline\\|cmidrule\\(?:([^)]*)\\)?{[^}]*}\\)")
             (had-rule (string-match-p rule-re chunk))
             (content (string-trim (replace-regexp-in-string rule-re "" chunk))))
        (when (and had-rule (= (length rows) 1)
                   (string-match-p "\\\\midrule\\|\\\\hline" chunk))
          (push 'hline rows))
        (unless (string-empty-p content)
          (push (mapcar (lambda (c) (org-babel-read (latex-babel--strip-cell c) t))
                        (latex-babel--split-cells content))
                rows))))
    (nreverse rows)))

(defun latex-babel--split-cells (row)
  "Split the tabular ROW text at each & that is not escaped as \\&."
  (let ((guard "\0LBAMP\0"))
    (mapcar (lambda (cell) (string-replace guard "\\&" cell))
            (split-string (string-replace "\\&" guard row) "&"))))

(defun latex-babel--tabular-at-point ()
  "Return the rows of the first tabular within six lines of point.
Return nil when no tabular begins in that range."
  (save-excursion
    (let ((limit (save-excursion (forward-line 6) (point))))
      (when (re-search-forward
             "\\\\begin{\\(tabular\\*?\\|tabularx\\|longtable\\|array\\)}" limit t)
        (let ((env (match-string-no-properties 1)))
          ;; Skip the column specification, and the width argument of
          ;; tabular* and tabularx.
          (when (member env '("tabular*" "tabularx"))
            (forward-sexp 1))
          (skip-chars-forward " \t")
          (when (looking-at "\\[") (forward-sexp 1))
          (when (looking-at "{") (forward-sexp 1))
          (let ((start (point)))
            (when (re-search-forward (concat "\\\\end{" (regexp-quote env) "}") nil t)
              (latex-babel-parse-tabular
               (buffer-substring-no-properties start (match-beginning 0))))))))))

;;; Reading inserted results back

(defun latex-babel-read-results-at-point ()
  "Read the results that start on the line at point and return a value.
Point must be on the line after a %#+RESULTS: line.  A tabular
\(also inside a table float) gives a list of rows, an itemize gives
a list of strings, a one-line \\includegraphics, \\input or
\\VerbatimInput gives its file name, raw fences give the raw text,
and any other environment gives its text, read as a number when it
is one."
  (save-excursion
    (let ((case-fold-search nil))
      (cond
       ((looking-at latex-babel-single-line-result-regexp)
        (match-string-no-properties 1))
       ((looking-at "^[ \t]*%#\\+begin_raw_results[ \t]*$")
        (let ((start (progn (forward-line 1) (point))))
          (when (re-search-forward "^[ \t]*%#\\+end_raw_results" nil t)
            (string-trim-right
             (buffer-substring-no-properties start (line-beginning-position))
             "[\n]+"))))
       ((looking-at "^[ \t]*\\\\begin{itemize}")
        (let ((start (point)) items)
          (when (re-search-forward "^[ \t]*\\\\end{itemize}" nil t)
            (let ((end (point)))
              (goto-char start)
              (while (re-search-forward "^[ \t]*\\\\item[ \t]*\\(.*\\)$" end t)
                (push (match-string-no-properties 1) items))))
          (nreverse items)))
       ((looking-at "^[ \t]*\\\\begin{\\(?:table\\|tabular\\*?\\)}")
        (latex-babel--tabular-at-point))
       ((looking-at "^[ \t]*\\\\begin{\\([^}\n]+\\)}")
        (let* ((env (match-string-no-properties 1))
               (start (progn (forward-line 1) (point))))
          (when (re-search-forward
                 (concat "^[ \t]*\\\\end{" (regexp-quote env) "}") nil t)
            (org-babel-read
             (string-trim-right
              (buffer-substring-no-properties start (match-beginning 0))
              "[\n]+")
             t))))))))

;;; Finding named things

(defun latex-babel-find-named (name)
  "Find the element called NAME in the buffer.
Return (block . BLOCK), (table . ROWS), (results . VALUE), or nil."
  (let ((case-fold-search t)
        found)
    (save-excursion
      (save-match-data
        (goto-char (point-min))
        ;; A %#+name: line above a source block or a tabular.
        (while (and (not found)
                    (re-search-forward latex-babel-name-line-regexp nil t))
          (when (string= (match-string-no-properties 1) name)
            (forward-line 1)
            (while (looking-at "^[ \t]*%#\\+\\(?:name\\|headers?\\|caption\\|label\\):")
              (forward-line 1))
            (let ((block (save-excursion
                           (end-of-line)
                           (latex-babel-block-at-point))))
              (setq found
                    (cond
                     (block (cons 'block block))
                     (t (let ((rows (latex-babel--tabular-at-point)))
                          (and rows (cons 'table rows)))))))))
        ;; A %#+RESULTS: name line whose results are a tabular or verbatim.
        (unless found
          (goto-char (point-min))
          (while (and (not found)
                      (re-search-forward latex-babel-results-line-regexp nil t))
            (when (string= (match-string-no-properties 2) name)
              (forward-line 1)
              (setq found (cons 'results (latex-babel-read-results-at-point))))))))
    found))

;;; Resolving one reference

(defun latex-babel--split-ref (ref)
  "Split REF, such as \"block(n=3)[1:2]\", into its parts.
Return (NAME ARGS INDEX), where ARGS and INDEX may be nil."
  (let ((ref (string-trim ref))
        name args index)
    (when (string-match "\\[\\([^]]*\\)\\]\\'" ref)
      (setq index (match-string 1 ref)
            ref (substring ref 0 (match-beginning 0))))
    (if (string-match "\\`\\([^(]+\\)(\\(.*\\))\\'" ref)
        (setq name (string-trim (match-string 1 ref))
              args (match-string 2 ref))
      (setq name ref))
    (list name args index)))

(defun latex-babel--named-value (found args)
  "Return the value of FOUND, an element from `latex-babel-find-named'.
A block runs with ARGS, the text between the parentheses of a call."
  (pcase (car found)
    ('block
     (latex-babel-evaluate-block
      (cdr found)
      (and args
           (mapcar (lambda (a) (cons :var (string-trim a)))
                   (org-babel-ref-split-args args)))))
    (_ (cdr found))))

(defun latex-babel--lookup-named (name args)
  "Return (VALUE) for the element called NAME, or nil when none exists.
A block runs with ARGS, the text between the parentheses of a call.
Look in the current buffer, then in the other files of the document.
A name of the form FILE.tex:NAME looks only in FILE, which is read
relative to the current file's folder."
  (latex-babel--lookup name (lambda (found) (list (latex-babel--named-value found args)))))

(defun latex-babel--lookup (name fn)
  "Return the first non-nil value of FN on the element called NAME.
FN gets the element from `latex-babel-find-named' and runs in the
buffer that holds it.  Look in the current buffer, then in the other
files of the document, and last in the Library of Babel (see
latex-babel-lob.el).  A name of the form FILE.tex:NAME looks only
in FILE, which is read relative to the current file's folder."
  (if (string-match "\\`\\(.+\\.tex\\):\\(.+\\)\\'" name)
      (let* ((file (expand-file-name (match-string 1 name)
                                     (let ((here (latex-babel-current-file)))
                                       (if here (file-name-directory here) default-directory))))
             (inner (match-string 2 name)))
        (unless (file-readable-p file)
          (user-error "Cannot read %s for the reference %s" file name))
        (latex-babel-with-file-buffer file
          (let ((found (latex-babel-find-named inner)))
            (and found (funcall fn found)))))
    (or (latex-babel-project-find
         (lambda ()
           (let ((found (latex-babel-find-named name)))
             (and found (funcall fn found)))))
        ;; Last, the Library of Babel.  Its blocks run here.
        (let ((lob (latex-babel-lob-block name)))
          (and lob (funcall fn (cons 'block lob)))))))

(defun latex-babel-with-named-block (name fn)
  "Call FN with the source block called NAME and return FN's value.
FN runs in the buffer that holds the block, which may be another
file of the document; a name of the form FILE.tex:NAME looks only in
FILE.  Signal a user error when no source block has that name, or
when the name comes back to a block that is already running."
  (when (member name latex-babel--ref-stack)
    (user-error "Circular call: %s"
                (string-join (reverse (cons name latex-babel--ref-stack)) " -> ")))
  (let ((latex-babel--ref-stack (cons name latex-babel--ref-stack)))
    (car (or (latex-babel--lookup name (lambda (found)
                                         (when (eq (car found) 'block)
                                           (list (funcall fn (cdr found))))))
             (user-error "No source block named %s" name)))))

(defun latex-babel-resolve-ref (ref)
  "Return the value that the reference string REF points to.
Look in the current buffer first and then in the other files of the
document.  Signal a user error when nothing has that name."
  (pcase-let ((`(,name ,args ,index) (latex-babel--split-ref ref)))
    (when (member name latex-babel--ref-stack)
      (user-error "Circular :var reference: %s"
                  (string-join (reverse (cons name latex-babel--ref-stack)) " -> ")))
    (let* ((latex-babel--ref-stack (cons name latex-babel--ref-stack))
           (value (car (or (latex-babel--lookup-named name args)
                           (user-error "No block, table or results named %s" name)))))
      (if index (org-babel-ref-index-list index value) value))))

(defun latex-babel--literal-value (text)
  "Return the literal value written as TEXT, or the symbol `not-literal'."
  (let ((s (string-trim text)))
    (cond
     ((string-match-p "\\`[-+]?[0-9]*\\.?[0-9]+\\(?:[eE][-+]?[0-9]+\\)?\\'" s)
      (string-to-number s))
     ((string-match-p "\\`\".*\"\\'" s) (org-babel-read s t))
     ((string= s "*this*")
      ;; The result that a :post block works on, as in Org.
      (if (boundp '*this*)
          (symbol-value '*this*)
        (user-error "*this* has a value only in a :post block's arguments")))
     ((string-match-p "\\`['(\\[]" s) (org-babel-read s))
     (t 'not-literal))))

(defun latex-babel-resolve-vars (params)
  "Return PARAMS with every string :var entry turned into (NAME . VALUE).
Literal values are read directly.  Other values are looked up in
the buffer with `latex-babel-resolve-ref'."
  (mapcar
   (lambda (pair)
     (if (and (eq (car pair) :var) (stringp (cdr pair)))
         (let ((spec (cdr pair)))
           (unless (string-match "\\`[ \t]*\\([^ \t=]+\\)[ \t]*=[ \t]*\\(.*?\\)[ \t]*\\'" spec)
             (user-error "Cannot read :var %s; use NAME=VALUE" spec))
           (let* ((var (intern (match-string 1 spec)))
                  (text (match-string 2 spec))
                  (lit (latex-babel--literal-value text)))
             (cons :var (cons var (if (eq lit 'not-literal)
                                      (latex-babel-resolve-ref text)
                                    lit)))))
       pair))
   params))

(provide 'latex-babel-ref)
;;; latex-babel-ref.el ends here
