;;; latex-babel-results.el --- Write block results as LaTeX -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Blaine Mooers

;; Author: Blaine Mooers <blaine-mooers@ou.edu>
;; URL: https://github.com/MooersLab/latex-babel-el

;; This file is not part of GNU Emacs.
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; This file "plates the food".  A language backend returns a Lisp
;; value: a string, a number, a list, or a list of lists.  The functions
;; here turn that value into LaTeX and put it below the source block.
;;
;;   string or number        -> lbresults (verbatim) environment
;;   list of lists           -> booktabs tabular, optionally in a table float
;;   :results list           -> itemize
;;   :results raw or latex   -> the text itself, between comment fences
;;   :results file           -> \includegraphics, \input or \VerbatimInput

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'latex-babel-parse)

(defcustom latex-babel-results-environment "lbresults"
  "LaTeX environment that wraps verbatim results.
The default \"lbresults\" comes from latex-babel.sty.  Use
\"verbatim\" when the document does not load that style file."
  :type 'string
  :group 'latex-babel)

(defcustom latex-babel-graphics-extensions
  '("pdf" "png" "jpg" "jpeg" "eps" "svg")
  "File extensions that are inserted with \\includegraphics.
Files ending in .tex are inserted with \\input.  Any other file is
inserted with \\VerbatimInput from the fancyvrb package."
  :type '(repeat string)
  :group 'latex-babel)

(defcustom latex-babel-escape-table-cells t
  "Whether to escape LaTeX special characters in table cells.
When non-nil, characters such as & % $ # _ { } ~ ^ \\ in a cell are
written so that LaTeX prints them literally.  Turn this off when the
cells hold LaTeX markup on purpose."
  :type 'boolean
  :group 'latex-babel)

;;; Small helpers

(defun latex-babel--param (params key)
  "Return the value of KEY in PARAMS as a trimmed string, or nil."
  (let ((v (cdr (assq key params))))
    (cond ((null v) nil)
          ((stringp v) (let ((s (string-trim v))) (unless (string-empty-p s) s)))
          (t (format "%s" v)))))

(defun latex-babel-escape (text)
  "Escape LaTeX special characters in TEXT."
  (replace-regexp-in-string
   "[\\\\&%$#_{}~^]"
   (lambda (ch)
     (pcase ch
       ("\\" "\\textbackslash{}")
       ("~" "\\textasciitilde{}")
       ("^" "\\textasciicircum{}")
       (_ (concat "\\" ch))))
   text t t))

(defun latex-babel--cell (value)
  "Return table cell VALUE as LaTeX text."
  (let ((s (if (stringp value) value (format "%s" value))))
    (if latex-babel-escape-table-cells (latex-babel-escape s) s)))

(defun latex-babel--wrap-float (env body params)
  "Wrap BODY in a float ENV when PARAMS give :caption or :label.
Return BODY unchanged otherwise."
  (let ((caption (latex-babel--param params :caption))
        (label (latex-babel--param params :label))
        (placement (or (latex-babel--param params :placement) "htbp")))
    (if (not (or caption label))
        body
      (concat "\\begin{" env "}[" placement "]\n"
              "\\centering\n"
              body "\n"
              (if caption (concat "\\caption{" caption "}\n") "")
              (if label (concat "\\label{" label "}\n") "")
              "\\end{" env "}"))))

;;; Formatters

(defun latex-babel-value-to-string (value)
  "Turn the Lisp VALUE from a backend into plain text."
  (cond
   ((null value) "")
   ((stringp value) (string-trim-right value "[\n]+"))
   ((listp value)
    (mapconcat (lambda (row)
                 (cond ((eq row 'hline) "----")
                       ((listp row) (mapconcat (lambda (c) (format "%s" c)) row "  "))
                       (t (format "%s" row))))
               value "\n"))
   (t (format "%s" value))))

(defun latex-babel--begin-line (env arg)
  "Return the \\begin{ENV} text with ARG after it.
ARG, when non-nil, becomes the first argument, as in
\\begin{minted}{org}.  An ARG that starts with [ or { is written as
it is, so \"[frame=single]{python}\" gives options and an argument."
  (concat "\\begin{" env "}"
          (cond ((null arg) "")
                ((string-match-p "\\`[[{]" arg) arg)
                (t (concat "{" arg "}")))))

(defun latex-babel--wrap-env (env arg text)
  "Return TEXT inside \\begin{ENV} and \\end{ENV}.
ARG, when non-nil, becomes the first argument; see
`latex-babel--begin-line'.  Signal a user error when TEXT holds a line
that would end the environment early and break the document."
  (when (string-match-p (concat "^[ \t]*\\\\end{" (regexp-quote env) "}") text)
    (user-error "Result contains \\end{%s}, which would break the document" env))
  (concat (latex-babel--begin-line env arg) "\n"
          (if (string-empty-p text) "" (concat text "\n"))
          "\\end{" env "}"))

(defun latex-babel-format-verbatim (value)
  "Return VALUE as an environment named by `latex-babel-results-environment'."
  (latex-babel--wrap-env latex-babel-results-environment nil
                         (latex-babel-value-to-string value)))

(defun latex-babel--numeric-column-p (rows col)
  "Return non-nil when every cell in column COL of ROWS is a number."
  (cl-every (lambda (row)
              (let ((cell (nth col row)))
                (or (numberp cell)
                    (and (stringp cell)
                         (string-match-p "\\`[ \t]*[-+]?[0-9.]+\\(?:[eE][-+]?[0-9]+\\)?[ \t]*\\'" cell)))))
            rows))

(defun latex-babel-table-to-tabular (table &optional params)
  "Return TABLE, a list of rows, as a booktabs tabular.
A row may be the symbol `hline'.  When the second row is `hline',
the first row is the header and gets a \\midrule below it.  When
PARAMS hold :colnames as a list, that list becomes the header.
Numeric columns are right aligned and the others left aligned.
With :caption or :label in PARAMS the tabular goes in a table float."
  (let* ((colnames (cdr (assq :colnames params)))
         (table (if (and (consp colnames) (cl-every #'atom colnames)
                         (not (eq (cadr table) 'hline)))
                    (append (list colnames 'hline) table)
                  table))
         (has-header (eq (cadr table) 'hline))
         (header (and has-header (car table)))
         (rows (cl-remove-if-not #'listp (if has-header (cddr table) table)))
         (ncols (apply #'max 1 (mapcar #'length (cons header rows))))
         (align (or (latex-babel--param params :align)
                    (mapconcat (lambda (i)
                                 (if (and rows (latex-babel--numeric-column-p rows i)) "r" "l"))
                               (number-sequence 0 (1- ncols)) "")))
         (line (lambda (row)
                 (concat (mapconcat #'latex-babel--cell
                                    (append row (make-list (- ncols (length row)) ""))
                                    " & ")
                         " \\\\")))
         (body-lines
          (mapcar (lambda (row) (if (eq row 'hline) "\\midrule" (funcall line row)))
                  (if has-header (cddr table) table)))
         (tabular (concat "\\begin{tabular}{" align "}\n"
                          "\\toprule\n"
                          (if header (concat (funcall line header) "\n\\midrule\n") "")
                          (mapconcat #'identity body-lines "\n")
                          (if body-lines "\n" "")
                          "\\bottomrule\n"
                          "\\end{tabular}")))
    (latex-babel--wrap-float "table" tabular params)))

(defun latex-babel-format-list (value)
  "Return VALUE, a list or a string, as an itemize environment."
  (let ((items (cond ((listp value) (mapcar (lambda (x) (if (consp x) (car x) x)) value))
                     (t (split-string (format "%s" value) "\n" t)))))
    (concat "\\begin{itemize}\n"
            (mapconcat (lambda (x) (concat "\\item " (format "%s" x))) items "\n")
            "\n\\end{itemize}")))

(defcustom latex-babel-org-results-environment '("minted" . "org")
  "Environment for results that are Org text, as (ENV . ARGUMENT).
Results with :results org, and every result of a Jupyter block, go
into \\begin{ENV}{ARGUMENT}, so the default writes a minted block
in the org language.  Set ARGUMENT to nil for an environment that
takes no argument, such as (\"verbatim\" . nil)."
  :type '(cons (string :tag "Environment") (choice (string :tag "Argument") (const nil)))
  :group 'latex-babel)

(defun latex-babel-format-org (value)
  "Return VALUE, which is Org text, in `latex-babel-org-results-environment'."
  (latex-babel--wrap-env (car latex-babel-org-results-environment)
                         (cdr latex-babel-org-results-environment)
                         (string-trim-right (latex-babel-value-to-string value))))

(defun latex-babel-format-raw (value)
  "Return VALUE as raw LaTeX between comment fences."
  (let ((text (latex-babel-value-to-string value)))
    (when (string-match-p "^[ \t]*%#\\+end_raw_results" text)
      (user-error "Result contains %%#+end_raw_results, which would break the document"))
    (concat "%#+begin_raw_results\n"
            (if (string-empty-p text) "" (concat text "\n"))
            "%#+end_raw_results")))

(defun latex-babel-format-file (file params)
  "Return LaTeX code to display FILE, using PARAMS for options.
Graphics get \\includegraphics, with :width as an option and with a
figure float when :caption or :label is given.  Org's :file-desc,
the text of a link to the file, becomes the caption when there is
no :caption, because a caption is what describes a figure in LaTeX."
  (let* ((desc (latex-babel--param params :file-desc))
         (params (if (and desc (not (latex-babel--param params :caption)))
                     (cons (cons :caption desc) params)
                   params))
         (ext (downcase (or (file-name-extension file) "")))
         (stem (if (member ext '("tex")) (file-name-sans-extension file) file)))
    (cond
     ((member ext latex-babel-graphics-extensions)
      (let* ((width (latex-babel--param params :width))
             (opts (or (latex-babel--param params :graphics-options)
                       (and width (concat "width=" width)))))
        (latex-babel--wrap-float
         "figure"
         (concat "\\includegraphics" (if opts (concat "[" opts "]") "") "{" file "}")
         params)))
     ((string= ext "tex") (concat "\\input{" stem "}"))
     (t (concat "\\VerbatimInput{" file "}")))))

(defun latex-babel--table-like-p (value)
  "Return non-nil when VALUE should become a table."
  (and (consp value)
       (cl-some #'consp value)))

;;; Choosing the format

(defun latex-babel--result-kind (value rp)
  "Return the kind of result that VALUE becomes under result params RP.
The kind is one of the symbols org, file, raw, list, verbatim, table
and row."
  (cond
   ((member "org" rp) 'org)
   ((member "file" rp) 'file)
   ;; LaTeX has no drawers; raw fences play the same part of a
   ;; container whose text is used as it is.
   ((or (member "raw" rp) (member "latex" rp) (member "drawer" rp)) 'raw)
   ((member "list" rp) 'list)
   ((or (member "verbatim" rp) (member "scalar" rp) (member "output" rp)) 'verbatim)
   ((or (member "table" rp) (member "vector" rp) (latex-babel--table-like-p value)) 'table)
   ;; A flat list returned as a value becomes one table row, as in Org.
   ((and (consp value) (member "value" rp)) 'row)
   (t 'verbatim)))

(defun latex-babel-wrap-spec (params)
  "Return (ENV . ARG) from the :wrap header argument in PARAMS, or nil.
A bare :wrap uses `latex-babel-results-environment'.  \":wrap ENV\"
names the environment, and the text after ENV becomes its argument,
so \":wrap minted python\" gives \\begin{minted}{python}.  Text that
starts with [ or { is written as it is, as in \":wrap
minted[frame=single]{python}\"."
  (let ((cell (assq :wrap params)))
    (when cell
      (let ((v (string-trim (format "%s" (or (cdr cell) "")))))
        (if (or (string-empty-p v)
                (not (string-match "\\`\\([^][{} \t]+\\)[ \t]*\\(.*\\)\\'" v)))
            (cons latex-babel-results-environment nil)
          (let ((env (match-string 1 v))
                (rest (match-string 2 v)))
            (cons env (and (not (string-empty-p rest)) rest))))))))

(defun latex-babel--format-by-kind (kind value params)
  "Return the LaTeX text for VALUE formatted as KIND.
KIND is a symbol from `latex-babel--result-kind': org, file, raw,
list, table, row or verbatim.  PARAMS are the block's processed
header arguments, which tables and files read."
  (pcase kind
    ('org (latex-babel-format-org value))
    ('file (latex-babel-format-file (format "%s" value) params))
    ('raw (latex-babel-format-raw value))
    ('list (latex-babel-format-list value))
    ('table (latex-babel-table-to-tabular
             (cond ((latex-babel--table-like-p value) value)
                   ((listp value) (list value))
                   (t (list (list value))))
             params))
    ('row (latex-babel-table-to-tabular (list value) params))
    (_ (latex-babel-format-verbatim value))))

(defun latex-babel-format-result (value params)
  "Return the LaTeX text for VALUE, chosen by the :result-params in PARAMS.
With :wrap, text results (verbatim, raw and Org text) go straight
into the named environment instead of the usual one, as Org does
with #+begin_ENV.  Tables, lists and files are formatted as usual
and then put inside the named environment."
  (let* ((rp (cdr (assq :result-params params)))
         (kind (latex-babel--result-kind value rp))
         (wrap (latex-babel-wrap-spec params)))
    (if (and wrap (memq kind '(org raw verbatim)))
        (latex-babel--wrap-env (car wrap) (cdr wrap)
                               (string-trim-right (latex-babel-value-to-string value)))
      (let ((text (latex-babel--format-by-kind kind value params)))
        (if wrap
            ;; The formatted text may hold the same environment, such as
            ;; a tabular inside :wrap tabular; the results reader counts
            ;; nested environments, so no check is needed here.
            (concat (latex-babel--begin-line (car wrap) (cdr wrap)) "\n"
                    text "\n\\end{" (car wrap) "}")
          text)))))

;;; Appending and prepending

;; With :results append or prepend, new results join the old ones
;; instead of replacing them, like adding a line to a lab notebook
;; instead of tearing out the page.  The results of one block must
;; stay one piece of LaTeX that the results reader can find again, so
;; the two are joined in one of three ways:
;;
;;   - two booktabs tabulars with the same columns: the new data rows
;;     go into the old table, above or below the old rows;
;;   - two environments with the same \begin line, or two raw fences:
;;     the new text goes inside the old environment;
;;   - anything else: both go between %#+begin_raw_results fences.

(defun latex-babel--split-lines-env (text)
  "Return (FIRST INNER LAST) of TEXT, one environment over many lines.
FIRST and LAST are its first and last lines and INNER the lines
between, or nil when TEXT has fewer than two lines."
  (let ((lines (split-string text "\n")))
    (when (cdr lines)
      (list (car lines)
            (butlast (cdr lines))
            (car (last lines))))))

(defun latex-babel--tabular-parts (text)
  "Split TEXT, a booktabs tabular that latex-babel wrote, into three parts.
Return (HEAD ROWS TAIL) as lists of lines, where HEAD holds the
\\begin line, \\toprule and any header row with its \\midrule, ROWS
the data rows, and TAIL \\bottomrule and \\end{tabular}.  Return nil
when TEXT does not have that shape."
  (let ((parts (latex-babel--split-lines-env text)))
    (when (and parts
               (string-prefix-p "\\begin{tabular}" (nth 0 parts))
               (equal (nth 2 parts) "\\end{tabular}"))
      (let ((inner (nth 1 parts)))
        (when (and (equal (car inner) "\\toprule")
                   (equal (car (last inner)) "\\bottomrule"))
          (let* ((middle (butlast (cdr inner)))
                 (header-p (equal (nth 1 middle) "\\midrule"))
                 (head-n (if header-p 2 0)))
            (list (cons (nth 0 parts) (cons "\\toprule" (cl-subseq middle 0 head-n)))
                  (nthcdr head-n middle)
                  (list "\\bottomrule" "\\end{tabular}"))))))))

(defun latex-babel--raw-inner (text)
  "Return the text between the raw fences of TEXT, or nil when it has none."
  (let ((parts (latex-babel--split-lines-env text)))
    (when (and parts
               (string-match-p "\\`[ \t]*%#\\+begin_raw_results" (nth 0 parts))
               (string-match-p "\\`[ \t]*%#\\+end_raw_results" (nth 2 parts)))
      (string-join (nth 1 parts) "\n"))))

(defun latex-babel-merge-results (old new mode)
  "Return one results text that joins OLD and NEW.
MODE is append, which puts NEW after OLD, or prepend, which puts it
before.  See the commentary above for how the two are joined."
  (let ((join (lambda (a b) (if (eq mode 'prepend) (append b a) (append a b))))
        (old-tab (latex-babel--tabular-parts old))
        (new-tab (latex-babel--tabular-parts new))
        (old-env (latex-babel--split-lines-env old))
        (new-env (latex-babel--split-lines-env new)))
    (cond
     ((and old-tab new-tab (equal (car (nth 0 old-tab)) (car (nth 0 new-tab))))
      (string-join (append (nth 0 old-tab)
                           (funcall join (nth 1 old-tab) (nth 1 new-tab))
                           (nth 2 old-tab))
                   "\n"))
     ((and old-env new-env
           (string-match-p "\\`[ \t]*\\\\begin{" (nth 0 old-env))
           (equal (nth 0 old-env) (nth 0 new-env))
           (equal (nth 2 old-env) (nth 2 new-env)))
      (string-join (append (list (nth 0 old-env))
                           (funcall join (nth 1 old-env) (nth 1 new-env))
                           (list (nth 2 old-env)))
                   "\n"))
     (t
      (let ((a (or (latex-babel--raw-inner old) old))
            (b (or (latex-babel--raw-inner new) new)))
        (string-join (append (list "%#+begin_raw_results")
                             (funcall join
                                      (if (string-empty-p a) nil (list a))
                                      (if (string-empty-p b) nil (list b)))
                             (list "%#+end_raw_results"))
                     "\n"))))))

;;; Insertion

(defun latex-babel-insert-result (result params block &optional hash)
  "Insert RESULT below BLOCK as PARAMS say, and return RESULT.
Replace any earlier results of the block, or, with :results append
or prepend, join the new results to them.  When HASH is non-nil it
is written into the %#+RESULTS line for caching."
  (let ((rp (cdr (assq :result-params params))))
    (cond
     ((member "none" rp) result)
     ((member "silent" rp)
      (message "%s" (latex-babel-value-to-string result))
      result)
     (t
      (let* ((name (latex-babel-block-name block))
             (region (latex-babel-result-region block))
             (body (latex-babel-format-result result params))
             (mode (cond ((member "append" rp) 'append)
                         ((member "prepend" rp) 'prepend)))
             (body (if (and mode region)
                       (let ((old (save-excursion
                                    (goto-char (car region))
                                    (forward-line 1)
                                    (if (> (point) (cdr region))
                                        ""
                                      (buffer-substring-no-properties
                                       (point) (cdr region))))))
                         (if (string-empty-p old)
                             body
                           (latex-babel-merge-results old body mode)))
                     body))
             (text (concat "%#+RESULTS" (if hash (format "[%s]" hash) "") ":"
                           (if name (concat " " name) "") "\n"
                           body)))
        (save-excursion
          (if region
              (progn (delete-region (car region) (cdr region))
                     (goto-char (car region)))
            (goto-char (latex-babel-block-end block))
            (insert "\n"))
          (insert text))
        result)))))

(provide 'latex-babel-results)
;;; latex-babel-results.el ends here
