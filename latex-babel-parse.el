;;; latex-babel-parse.el --- Find and read source blocks in LaTeX -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Blaine Mooers

;; Author: Blaine Mooers <blaine-mooers@ou.edu>
;; URL: https://github.com/MooersLab/latex-babel-el

;; This file is not part of GNU Emacs.
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; This file is the "waiter" of latex-babel.  It finds the source block
;; at point, reads its %#+ header comments, works out the language, and
;; records where the block and its results live in the buffer.  It does
;; not run anything.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'ob-core)
(require 'latex-babel-project)

(defcustom latex-babel-src-environments
  '(("minted" . argument)
    ("lbsrc" . argument)
    ("lstlisting" . language-option)
    ("Verbatim" . nil))
  "LaTeX environments that latex-babel treats as source blocks.
Each entry is (ENVIRONMENT . METHOD).  METHOD says where the
language name is written.  The symbol `argument' means the first
mandatory argument, as in \\begin{minted}{python}.  The symbol
`language-option' means a language= key in the optional argument,
as in \\begin{lstlisting}[language=Python].  nil means that the
block must name its language with a :lang header argument."
  :type '(alist :key-type (string :tag "Environment")
                :value-type (choice (const :tag "Mandatory argument" argument)
                                    (const :tag "language= option" language-option)
                                    (const :tag "Only :lang header" nil)))
  :group 'latex-babel)

(defcustom latex-babel-language-aliases
  '(("py" . "python")
    ("python3" . "python")
    ("r" . "R")
    ("s" . "R")
    ("elisp" . "emacs-lisp")
    ("emacs" . "emacs-lisp")
    ("jl" . "julia")
    ("console" . "shell"))
  "Map language names used by minted or listings to org-babel names.
Matching ignores case.  A name that is not listed is passed on
unchanged after it is turned into lower case."
  :type '(alist :key-type string :value-type string)
  :group 'latex-babel)

(defconst latex-babel-header-line-start-regexp "^[ \t]*%#\\+headers?:"
  "Regexp for the start of a %#+header: or %#+headers: comment line.")

(defconst latex-babel--header-line-regexp
  "^[ \t]*%#\\+\\(name\\|headers?\\):[ \t]*\\(.*?\\)[ \t]*$"
  "Regexp for a %#+name: or %#+header: comment line.")

(defconst latex-babel-name-line-regexp
  "^[ \t]*%#\\+name:[ \t]*\\(.*?\\)[ \t]*$"
  "Regexp for a %#+name: comment line.  Group 1 is the name.")

(defconst latex-babel-results-line-regexp
  "^[ \t]*%#\\+RESULTS\\(?:\\[\\([^]\n]*\\)\\]\\)?:[ \t]*\\(.*?\\)[ \t]*$"
  "Regexp for a %#+RESULTS: comment line.
Group 1 is an optional cache hash and group 2 the block name.")

(cl-defstruct (latex-babel-block (:constructor latex-babel-block--create)
                                 (:copier nil))
  "A source block found in a LaTeX buffer.
All positions are buffer positions at the time of parsing.  A block
from the Library of Babel has no positions; its header arguments are
in PARAMS instead of HEADER-STRING."
  lang          ; org-babel language name, or nil if unknown
  body          ; the code, with common indentation removed
  header-string ; all %#+header: text joined by spaces
  name          ; value of %#+name:, or nil
  env           ; environment name, such as \"minted\"
  header-begin  ; start of the first header comment line
  begin         ; start of the \begin line
  end           ; end of the \end line
  body-begin    ; start of the first code line
  body-end      ; start of the \end line
  params)       ; header arguments already parsed, as an alist, or nil

(defun latex-babel-begin-regexp ()
  "Return a regexp that matches the \\begin line of any source block."
  (concat "^[ \t]*\\\\begin{"
          (regexp-opt (mapcar #'car latex-babel-src-environments) t)
          "}"))

(defun latex-babel-normalize-language (name)
  "Turn a minted or listings language NAME into an org-babel name."
  (when (and name (not (string-empty-p (string-trim name))))
    (let* ((clean (string-trim name))
           (alias (assoc-string clean latex-babel-language-aliases t)))
      (if alias (cdr alias) (downcase clean)))))

(defun latex-babel--language-from-begin (method after)
  "Read the language from a \\begin line, using METHOD.
AFTER is the position just after the \\begin{ENV} text."
  (save-excursion
    (goto-char after)
    (pcase method
      ('argument
       (when (looking-at "[ \t]*\\(?:\\[[^]\n]*\\]\\)?[ \t]*{\\([^}\n]+\\)}")
         (match-string-no-properties 1)))
      ('language-option
       (when (looking-at "[ \t]*\\[\\([^]\n]*\\(?:\\][^]\n]*\\)*\\)\\]")
         (let ((opts (match-string-no-properties 1)))
           (when (string-match
                  "\\(?:^\\|,\\)[ \t]*language[ \t]*=[ \t]*{?\\(?:\\[[^]]*\\]\\)?\\([^],}]+\\)"
                  opts)
             (match-string 1 opts))))))))

(defun latex-babel--header-lang (header-string)
  "Return the value of a :lang argument in HEADER-STRING, or nil."
  (let ((case-fold-search nil))
    (when (string-match "\\(?:^\\|[ \t]\\):lang[ \t]+\\([^ \t]+\\)" header-string)
      (match-string 1 header-string))))

(defun latex-babel--results-env-p (begin)
  "Return non-nil when results, not code, follow the \\begin line at BEGIN.
That is the case when the line above it is a %#+RESULTS: line, as
for Org text from a Jupyter block shown in a minted org environment."
  (save-excursion
    (goto-char begin)
    (and (zerop (forward-line -1))
         (let ((case-fold-search t))
           (looking-at latex-babel-results-line-regexp)))))

(defun latex-babel--read-header-lines (begin)
  "Read the %#+ header comment lines just above position BEGIN.
BEGIN is the start of a block's \\begin line.  Walk upward while the
lines are header lines and return (HEADER-BEGIN NAME HEADERS):
HEADER-BEGIN is the start of the topmost header line, or BEGIN when
there is none; NAME is the value of the %#+name line, or nil; and
HEADERS lists the values of the other header lines, top line first."
  (save-excursion
    (let ((header-begin begin)
          name headers)
      (goto-char begin)
      (while (and (zerop (forward-line -1))
                  (let ((case-fold-search t))
                    (looking-at latex-babel--header-line-regexp)))
        (setq header-begin (point))
        (if (string= (downcase (match-string 1)) "name")
            (setq name (match-string-no-properties 2))
          (push (match-string-no-properties 2) headers)))
      (list header-begin name headers))))

(defun latex-babel--parse-block-at-begin ()
  "Parse the source block whose \\begin line the match data describes.
Point must be at the start of that line.  Return a
`latex-babel-block', or nil when the block has no \\end line or
when it sits right under a %#+RESULTS: line, because then it holds
the results of the block above."
  (let* ((env (match-string-no-properties 1))
         (after (match-end 0))
         (begin (line-beginning-position))
         (method (cdr (assoc env latex-babel-src-environments)))
         (begin-lang (latex-babel--language-from-begin method after))
         (body-begin (save-excursion (forward-line 1) (point)))
         (end-re (concat "^[ \t]*\\\\end{" (regexp-quote env) "}")))
    (save-excursion
      (goto-char body-begin)
      (when (and (not (latex-babel--results-env-p begin))
                 (re-search-forward end-re nil t))
        (pcase-let* ((body-end (line-beginning-position))
                     (end (line-end-position))
                     (`(,header-begin ,name ,headers)
                      (latex-babel--read-header-lines begin)))
          (let* ((header-string (string-join headers " "))
                 (lang (latex-babel-normalize-language
                        (or (latex-babel--header-lang header-string)
                            begin-lang)))
                 (raw (if (< body-begin body-end)
                          (buffer-substring-no-properties body-begin body-end)
                        "")))
            (latex-babel-block--create
             :lang lang
             :body (let ((code (string-remove-suffix "\n" raw)))
                     (latex-babel-remove-indent
                      code (latex-babel-common-indent code)))
             :header-string header-string
             :name (and name (not (string-empty-p name)) name)
             :env env
             :header-begin header-begin
             :begin begin
             :end end
             :body-begin body-begin
             :body-end body-end)))))))

;;; Indentation

;; A block's code is often indented to line up with the LaTeX around
;; it.  The parser removes the indentation that every line shares, and
;; the edit buffer and detangle put the same indentation back.  These
;; three functions are the only rule for that, so a block survives a
;; round trip unchanged.

(defun latex-babel-common-indent (text)
  "Return the leading whitespace that every non-blank line of TEXT shares.
Spaces and tabs are compared as written, so the result is a string
that starts every non-blank line."
  (let (indent)
    (dolist (line (split-string text "\n"))
      (unless (string-blank-p line)
        (string-match "\\`[ \t]*" line)
        (let ((this (match-string 0 line)))
          (setq indent
                (if (null indent)
                    this
                  (let ((n (compare-strings indent nil nil this nil nil)))
                    (if (eq n t) indent (substring indent 0 (1- (abs n))))))))))
    (or indent "")))

(defun latex-babel-remove-indent (text indent)
  "Return TEXT with INDENT removed from the start of each line.
Blank lines become empty."
  (mapconcat (lambda (l) (if (string-blank-p l) "" (string-remove-prefix indent l)))
             (split-string text "\n") "\n"))

(defun latex-babel-indent-lines (text indent)
  "Return TEXT with INDENT added to the start of each non-blank line."
  (mapconcat (lambda (l) (if (string-blank-p l) l (concat indent l)))
             (split-string text "\n") "\n"))

(defun latex-babel-block-at-point ()
  "Return the source block at point as a `latex-babel-block', or nil.
Point counts as inside a block when it is on a %#+ header line
above the block, on the \\begin or \\end line, or in the body."
  (save-excursion
    (save-match-data
      (let ((pos (point))
            (case-fold-search t))
        ;; From a header line, step down to the \begin line.
        (beginning-of-line)
        (while (and (looking-at latex-babel--header-line-regexp)
                    (zerop (forward-line 1))))
        (end-of-line)
        (let ((case-fold-search nil))
          (when (re-search-backward (latex-babel-begin-regexp) nil t)
            (goto-char (match-beginning 0))
            (let ((block (latex-babel--parse-block-at-begin)))
              (when (and block
                         (<= (latex-babel-block-header-begin block) pos)
                         (<= pos (latex-babel-block-end block)))
                block))))))))


(defun latex-babel-block-at-point-or-error ()
  "Return the source block at point, or signal a user error."
  (or (latex-babel-block-at-point)
      (user-error "No source block at point")))
(defconst latex-babel-single-line-result-regexp
  "^[ \t]*\\\\\\(?:includegraphics\\(?:\\[[^]\n]*\\]\\)?\\|input\\|VerbatimInput\\){\\([^}\n]*\\)}"
  "Regexp for a one-line result such as \\includegraphics{fig.pdf}.
Group 1 is the file name.")

(defun latex-babel-result-region (block)
  "Return (BEG . END) of the results that belong to BLOCK, or nil.
The results start at a %#+RESULTS: line that follows the block,
with only blank lines between them.  What follows that line decides
where the results end:

- a \\begin{ENV} line: the results end at the matching \\end{ENV};
- a %#+begin_raw_results line: the results end at %#+end_raw_results;
- a single \\includegraphics, \\input or \\VerbatimInput line: the
  results end at the end of that line;
- anything else: the results are only the %#+RESULTS: line.

Signal an error when a closing line is missing, so that a
hand-edited document is never damaged."
  (save-excursion
    (save-match-data
      (goto-char (latex-babel-block-end block))
      (when (zerop (forward-line 1))
        (skip-chars-forward " \t\n")
        (beginning-of-line)
        (let ((case-fold-search t))
          (when (looking-at latex-babel-results-line-regexp)
            (let ((beg (point))
                  (line-end (line-end-position)))
              (forward-line 1)
              (let ((case-fold-search nil))
                (cond
                 ((= line-end (point-max)) (cons beg line-end))
                 ((looking-at "^[ \t]*\\\\begin{\\([^}\n]+\\)}")
                  (let ((env (match-string-no-properties 1)))
                    (unless (latex-babel--forward-env-end env)
                      (user-error "Results at line %d have no \\end{%s}"
                                  (line-number-at-pos beg) env))
                    (cons beg (line-end-position))))
                 ((looking-at "^[ \t]*%#\\+begin_raw_results")
                  (unless (re-search-forward "^[ \t]*%#\\+end_raw_results" nil t)
                    (user-error "Results at line %d have no %%#+end_raw_results"
                                (line-number-at-pos beg)))
                  (cons beg (line-end-position)))
                 ((looking-at latex-babel-single-line-result-regexp)
                  (cons beg (line-end-position)))
                 (t (cons beg line-end)))))))))))

(defun latex-babel--forward-env-end (env)
  "Move past the \\end{ENV} that closes the \\begin{ENV} at point.
Nested environments with the same name are counted.  Return point,
or nil when no closing line exists."
  (let ((re (concat "\\\\\\(begin\\|end\\){" (regexp-quote env) "}"))
        (depth 0)
        found)
    (while (and (not found) (re-search-forward re nil t))
      (if (string= (match-string 1) "begin")
          (setq depth (1+ depth))
        (setq depth (1- depth))
        (when (zerop depth) (setq found (point)))))
    found))

(defconst latex-babel-property-start-regexp
  "^[ \t]*%#\\+PROPERTY:[ \t]*header-args\\(?::\\([^ \t+]+\\)\\)?"
  "Regexp for the start of a %#+PROPERTY: header-args line.
Group 1 is an optional language.  It also matches a line that is
still being typed, which completion needs.")

(defconst latex-babel--property-regexp
  (concat latex-babel-property-start-regexp
          "\\+?[ \t]+\\(.*?\\)[ \t]*$")
  "Regexp for a file-wide %#+PROPERTY: header-args line.
Group 1 is an optional language and group 2 the header arguments.")

(defun latex-babel-buffer-header-args (&optional lang)
  "Return the file-wide header argument text of the buffer.
Without LANG, read the %#+PROPERTY: header-args lines.  With LANG,
read the %#+PROPERTY: header-args:LANG lines.  Several lines are
joined in buffer order, so a later line wins over an earlier one.
In a chapter file of a larger document, the main file's lines come
first, so the chapter inherits them and can override them."
  (let ((case-fold-search t)
        parts)
    (save-excursion
      (save-match-data
        (goto-char (point-min))
        (while (re-search-forward latex-babel--property-regexp nil t)
          (let ((line-lang (match-string-no-properties 1)))
            (when (if lang
                      (and line-lang
                           (string= (latex-babel-normalize-language line-lang) lang))
                    (null line-lang))
              (push (match-string-no-properties 2) parts))))))
    (let ((inherited (latex-babel-master-header-args lang)))
      (string-join (delq nil (cons (and inherited (not (string-empty-p inherited)) inherited)
                                   (nreverse parts)))
                   " "))))

;;; Header arguments

(defun latex-babel--lang-defaults (lang)
  "Return the org-babel default header arguments for LANG, or nil."
  (when lang
    (let ((sym (intern (concat "org-babel-default-header-args:" lang))))
      (and (boundp sym) (eval sym t)))))

(defun latex-babel-block-raw-params (block &optional extra-params)
  "Return the unprocessed header arguments of BLOCK.
Merge, from weakest to strongest, the global org-babel defaults, the
language defaults, the file-wide %#+PROPERTY: header-args lines,
the file-wide header-args:LANG lines, the parsed header arguments
of a Library of Babel block, the block's own header arguments, and
EXTRA-PARAMS.  This is the only place that sets this
order, so every command sees the same header arguments.  :var values
are left as written; `latex-babel-process-params' resolves them."
  (let ((lang (latex-babel-block-lang block)))
    (org-babel-merge-params
     org-babel-default-header-args
     (latex-babel--lang-defaults lang)
     (org-babel-parse-header-arguments (latex-babel-buffer-header-args))
     (and lang (org-babel-parse-header-arguments
                (latex-babel-buffer-header-args lang)))
     (latex-babel-block-params block)
     (org-babel-parse-header-arguments (or (latex-babel-block-header-string block) ""))
     extra-params)))

;;; Whether a block may run

(defconst latex-babel--eval-off-values
  '((:eval . ("never" "no"))
    (:export . ("never" "no" "never-export" "no-export")))
  "Values of :eval that stop a block from running, by context.
A block with one of these values never runs in that context.  On
export, never-export and no-export also stop it, as in Org.")

(defun latex-babel-eval-allowed-p (params &optional context)
  "Return non-nil when a block with header arguments PARAMS may run.
CONTEXT is :eval (the default) for running from a command, or
:export for running while weaving.  PARAMS may be processed or
unprocessed header arguments; only :eval is read.  Every command
that runs blocks uses this one test, so they all skip the same
blocks."
  (let ((eval-arg (cdr (assq :eval params)))
        (off (cdr (assq (or context :eval) latex-babel--eval-off-values))))
    (not (member eval-arg off))))

(defun latex-babel-master-header-args (lang)
  "Return the %#+PROPERTY header text of the main file, for LANG or none.
Return nil when the current file is the main file, so a chapter file
inherits the defaults of its main file and can override them."
  (let ((here (latex-babel-current-file))
        (master (and latex-babel-project-lookup (latex-babel-master-file))))
    (when (and here master (file-readable-p master)
               (not (latex-babel-same-file-p here master)))
      (latex-babel-cached
       (list 'header-args (expand-file-name master) lang
             (latex-babel-file-version master))
       (lambda ()
         (latex-babel-with-file-buffer master
           (latex-babel-buffer-header-args lang)))))))

(defun latex-babel-find-file-plain (file)
  "Return a buffer visiting FILE, opened without choosing a major mode.
When FILE is already visited, return that buffer unchanged.
Otherwise open it in `fundamental-mode'.  latex-babel only reads the
text, and a broken or partly installed TeX mode (for example an
AUCTeX checkout without generated autoloads) would otherwise stop
batch commands from opening the file at all."
  (or (get-file-buffer file)
      (let ((auto-mode-alist nil)
            (magic-mode-alist nil)
            (magic-fallback-mode-alist nil)
            (interpreter-mode-alist nil)
            (major-mode-remap-alist nil)
            (enable-local-variables nil))
        (find-file-noselect file))))

(defun latex-babel-map-src-blocks (fn)
  "Call FN with each source block in the buffer, from top to bottom.
Return the list of values that FN returned."
  (let ((re (latex-babel-begin-regexp))
        (case-fold-search nil)
        values)
    (save-excursion
      (goto-char (point-min))
      (while (re-search-forward re nil t)
        (goto-char (match-beginning 0))
        (let ((block (save-excursion (latex-babel--parse-block-at-begin))))
          (if block
              (progn
                (push (save-excursion (funcall fn block)) values)
                (goto-char (latex-babel-block-end block)))
            (forward-line 1)))))
    (nreverse values)))

;;; Sections

(defconst latex-babel-section-levels
  '("part" "chapter" "section" "subsection" "subsubsection" "paragraph" "subparagraph")
  "LaTeX sectioning commands, from the highest level to the lowest.")

(defun latex-babel--section-regexp ()
  "Return a regexp for a sectioning command at the start of a line.
Group 1 is the command name without the backslash."
  (concat "^[ \t]*\\\\" (regexp-opt latex-babel-section-levels t) "\\*?[ \t]*[[{]"))

(defun latex-babel-section-bounds ()
  "Return (BEG . END) of the section that point is in.
The section starts at the nearest sectioning command at or above
point and ends at the next command of the same or a higher level,
at \\end{document}, or at the end of the buffer, so a \\section
includes its \\subsection parts, as an Org subtree includes its
children.  Before the first sectioning command, the section is the
text from the start of the buffer to that command."
  (save-excursion
    (save-match-data
      (let ((re (latex-babel--section-regexp))
            (case-fold-search nil))
        (end-of-line)
        (if (not (re-search-backward re nil t))
            (cons (point-min)
                  (progn (goto-char (point-min))
                         (if (re-search-forward re nil t)
                             (line-beginning-position)
                           (latex-babel--document-end))))
          (let* ((beg (line-beginning-position))
                 (level (cl-position (match-string 1) latex-babel-section-levels
                                     :test #'equal))
                 (end nil))
            (forward-line 1)
            (while (and (not end) (re-search-forward re nil t))
              (when (<= (cl-position (match-string 1) latex-babel-section-levels
                                     :test #'equal)
                        level)
                (setq end (line-beginning-position))))
            (cons beg (min (or end (point-max))
                           (progn (goto-char beg) (latex-babel--document-end))))))))))

(defun latex-babel--document-end ()
  "Return the start of the \\end{document} line after point, or the buffer end."
  (save-excursion
    (if (re-search-forward "^[ \t]*\\\\end{document}" nil t)
        (line-beginning-position)
      (point-max))))

(provide 'latex-babel-parse)
;;; latex-babel-parse.el ends here
