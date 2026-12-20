;;; latex-babel-weave.el --- Write a compile-ready LaTeX file and compile it -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Blaine Mooers

;; Author: Blaine Mooers <blaine-mooers@ou.edu>
;; URL: https://github.com/MooersLab/latex-babel-el

;; This file is not part of GNU Emacs.
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Weaving is the step that "sets the dining room for guests".  It
;; reads the document NAME.tex and writes NAME-woven.tex, which LaTeX
;; compiles.  The document itself is never changed.  For each source
;; block, :exports decides what the reader sees:
;;
;;   :exports code     the code only (Org's default)
;;   :exports results  the results only
;;   :exports both     the code and then the results
;;   :exports none     nothing
;;
;; All %#+ comment lines are removed.  Noweb references in shown code
;; are expanded when :noweb allows it on export (yes), removed with
;; :noweb strip-export, and left as written otherwise.
;;
;; Three ways to compile are offered:
;;
;;   - `latex-babel-compile' weaves and runs latexmk with `compile'.
;;   - `latex-babel-auctex-setup' adds a "LaTeX-Babel" entry to AUCTeX's
;;     C-c C-c menu.
;;   - `latex-babel-weave-batch' lets latexmk weave from a latexmkrc file;
;;     see examples/latexmkrc.
;;
;; The PDF keeps the document's name, because latexmk is called with
;; -jobname set to it.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'latex-babel-project)
(require 'ob-core)
(require 'latex-babel-parse)
(require 'latex-babel-noweb)
(require 'latex-babel-inline)
(require 'latex-babel-exec)

(defvar TeX-command-list)
(defvar TeX-expand-list)

(defcustom latex-babel-weave-suffix "-woven"
  "Text added to the document's base name to name the woven file."
  :type 'string
  :group 'latex-babel)

(defcustom latex-babel-weave-evaluate nil
  "Whether weaving runs the source blocks first.
nil uses the results that are already in the document, which is
fast and never runs code unexpectedly.  t runs every block before
weaving, except blocks with :eval never, no, never-export or
no-export; cached blocks whose results are up to date are not run
again.  The runs happen in a copy, so the document is not changed."
  :type 'boolean
  :group 'latex-babel)

(defcustom latex-babel-latexmk-command "latexmk"
  "The latexmk program."
  :type 'string
  :group 'latex-babel)

(defcustom latex-babel-latexmk-options "-pdf -interaction=nonstopmode -shell-escape"
  "Options passed to latexmk when compiling a woven file.
-shell-escape is needed by the minted package."
  :type 'string
  :group 'latex-babel)

(defvar latex-babel-weave-warnings nil
  "Warnings from the last weave, such as blocks whose results are missing.
This is a report for the user and for `latex-babel-weave-batch'.  The
weaving functions pass warnings to each other as return values, not
through this variable.")

;;; Helpers

(defun latex-babel-woven-file-name (file)
  "Return the woven file name for the LaTeX document FILE."
  (concat (file-name-sans-extension file) latex-babel-weave-suffix ".tex"))

(defun latex-babel--strip-noweb (body)
  "Remove noweb references from BODY.
A line that holds only a reference is removed entirely."
  (let ((re (org-babel-noweb-wrap)))
    (mapconcat
     #'identity
     (delq nil
           (mapcar (lambda (line)
                     (if (string-match-p re line)
                         (let ((stripped (replace-regexp-in-string re "" line t t)))
                           (if (string-blank-p stripped) nil stripped))
                       line))
                   (split-string body "\n")))
     "\n")))

(defun latex-babel--export-body (block params)
  "Return the code of BLOCK as the reader should see it, or nil.
PARAMS are the block's unprocessed header arguments.  Return nil
when the body is shown as written."
  (let ((noweb (cdr (assq :noweb params))))
    (cond
     ((equal noweb "strip-export")
      (latex-babel--strip-noweb (latex-babel-block-body block)))
     ((org-babel-noweb-p params :export)
      (latex-babel-expand-noweb (latex-babel-block-body block) :export))
     (t nil))))

(defun latex-babel--line-region (beg end)
  "Return (BEG2 . END2) that widens BEG..END to whole lines with the newline."
  (save-excursion
    (cons (progn (goto-char beg) (line-beginning-position))
          (progn (goto-char end)
                 (if (eobp) (point) (min (point-max) (1+ (line-end-position))))))))

(defun latex-babel--evaluate-for-export ()
  "Run every block, CALL line and inline call that may run on export.
This is the same loop as `latex-babel-execute-buffer', in the :export
context; see `latex-babel-block-runnable-p'.  :async blocks run
synchronously here, because the woven file needs their results."
  (let ((latex-babel--force-sync t))
    (latex-babel-execute-range nil nil :export)))

;;; Weaving

(defun latex-babel--woven-include-name (name)
  "Return the name to write in an include command in place of NAME."
  (let ((ext (file-name-extension name)))
    (concat (file-name-sans-extension name) latex-babel-weave-suffix
            (if (member ext '(nil "")) "" (concat "." ext)))))

(defun latex-babel--rewrite-includes (dir project-files)
  "Point include commands in the buffer at woven files.
Only commands that name one of PROJECT-FILES, the true names of the
files of the document being woven, change.  DIR is the main file's
folder, which LaTeX reads names from."
  (when project-files
    (let ((re (latex-babel-include-regexp))
          (case-fold-search nil))
      (goto-char (point-min))
      (while (re-search-forward re nil t)
        (let ((name (string-trim (match-string-no-properties 1)))
              (beg (match-beginning 0))
              (arg-beg (match-beginning 1))
              (arg-end (match-end 1)))
          (unless (latex-babel-commented-out-p beg)
            (when (member (file-truename (latex-babel-resolve-include name dir))
                          project-files)
              (goto-char arg-beg)
              (delete-region arg-beg arg-end)
              (insert (latex-babel--woven-include-name name)))))))))

(defun latex-babel-weave-string (&optional evaluate)
  "Return the woven text of the current buffer.
With EVALUATE, run the blocks first, in a copy of the buffer.  The
weave's warnings are put in `latex-babel-weave-warnings' for display."
  (let ((woven (latex-babel--weave-text evaluate nil)))
    (setq latex-babel-weave-warnings (cdr woven))
    (car woven)))

(defun latex-babel--weave-exports (params)
  "Return the :exports value in PARAMS, \"code\" when it is missing.
Signal a `user-error' for a value that is not code, results, both
or none."
  (let ((exports (or (cdr (assq :exports params)) "code")))
    (unless (member exports '("code" "results" "both" "none"))
      (user-error "Unknown :exports %s; use code, results, both or none" exports))
    exports))

(defun latex-babel--missing-results-warning (block exports)
  "Return the warning for BLOCK, whose :exports is EXPORTS, has no results."
  (format "line %d: %s block%s has :exports %s but no results"
          (line-number-at-pos (latex-babel-block-begin block))
          (latex-babel-block-lang block)
          (let ((name (latex-babel-block-name block)))
            (if name (format " %s" name) ""))
          exports))

(defun latex-babel--weave-block-plan (block)
  "Return (EDITS . WARNING) for weaving BLOCK.
EDITS is a list of ((BEG . END) . TEXT), each replacing the text
between BEG and END with TEXT.  The edits hide the code, the
results, or both, as the block's :exports asks.  WARNING is a
string when the block should show results but has none, else nil.
The buffer is not changed."
  (let* ((params (latex-babel-block-raw-params block))
         (exports (latex-babel--weave-exports params))
         (region (latex-babel-result-region block))
         (show-code (member exports '("code" "both")))
         (show-results (member exports '("results" "both")))
         (results-none (member "none" (split-string
                                       (or (cdr (assq :results params)) ""))))
         (edits nil)
         (warning nil))
    (when (and show-results (null region) (not results-none))
      (setq warning (latex-babel--missing-results-warning block exports)))
    (when (and region (not show-results))
      (push (cons (latex-babel--line-region (car region) (cdr region)) "") edits))
    (if show-code
        (let ((body (latex-babel--export-body block params)))
          (when body
            (push (cons (cons (latex-babel-block-body-begin block)
                              (latex-babel-block-body-end block))
                        (if (string-empty-p body) "" (concat body "\n")))
                  edits)))
      (push (cons (latex-babel--line-region
                   (latex-babel-block-header-begin block)
                   (latex-babel-block-end block))
                  "")
            edits))
    (cons edits warning)))

(defun latex-babel--apply-edits (edits)
  "Apply EDITS, a list of ((BEG . END) . TEXT), to the current buffer.
The edits must not overlap.  They are applied from the bottom up,
so each one's positions are still right when its turn comes."
  (dolist (edit (sort edits (lambda (a b) (> (caar a) (caar b)))))
    (delete-region (caar edit) (cdar edit))
    (goto-char (caar edit))
    (insert (cdr edit))))

(defun latex-babel--strip-header-comments ()
  "Delete every %#+ comment line left in the current buffer."
  (goto-char (point-min))
  (while (re-search-forward "^[ \t]*%#\\+.*\n?" nil t)
    (replace-match "")))

(defun latex-babel--weave-text (evaluate project-files)
  "Weave the current buffer and return (TEXT . WARNINGS).
With EVALUATE, run the blocks first, in a copy of the buffer.
PROJECT-FILES, when non-nil, are the true names of the files of a
document of several files, whose include commands are pointed at the
woven files.  WARNINGS is a list of strings, such as blocks whose
results are missing."
  (let ((text (buffer-substring-no-properties (point-min) (point-max)))
        (dir default-directory)
        (file (latex-babel-current-file))
        (master (latex-babel-master-file))
        (warnings nil))
    (with-temp-buffer
      (insert text)
      (setq default-directory dir)
      (setq latex-babel-source-file file)
      (when evaluate
        (latex-babel--evaluate-for-export))
      ;; First pass: decide every edit while all blocks are intact.
      ;; Second pass: apply them from the bottom up, so the positions
      ;; of the edits not yet applied stay valid.
      (let ((edits nil))
        (latex-babel-map-src-blocks
         (lambda (block)
           (pcase-let ((`(,block-edits . ,warning)
                        (latex-babel--weave-block-plan block)))
             (setq edits (append block-edits edits))
             (when warning (push warning warnings)))))
        (latex-babel--apply-edits edits))
      (latex-babel--strip-header-comments)
      (latex-babel--rewrite-includes (if master (file-name-directory master) dir)
                                     project-files)
      (cons (concat "% Woven by latex-babel"
                    (if file (concat " from " (file-name-nondirectory file)) "")
                    ".  Edit the source document, not this file.\n"
                    (buffer-string))
            (nreverse warnings)))))

(defun latex-babel--weave-to-file (out evaluate project-files)
  "Weave the current buffer into the file OUT and return its warnings.
EVALUATE and PROJECT-FILES are passed to `latex-babel--weave-text'."
  (let ((woven (latex-babel--weave-text evaluate project-files)))
    (with-temp-file out (insert (car woven)))
    (cdr woven)))

(defun latex-babel--report-weave (warnings outs)
  "Show WARNINGS, or else say that the woven files OUTS were written."
  (if warnings
      (display-warning 'latex-babel
                       (concat "Weave warnings:\n" (string-join warnings "\n"))
                       :warning)
    (message "latex-babel: wrote %s"
             (mapconcat #'file-name-nondirectory outs ", "))))

;;;###autoload
(defun latex-babel-weave (&optional evaluate)
  "Write the woven version of the current document and return its name.
With EVALUATE, or a prefix argument, or when
`latex-babel-weave-evaluate' is non-nil, run the blocks first.
In a document of several files, weave the main file and every file
it includes, and return the name of the main file's woven version."
  (interactive "P")
  (latex-babel-with-lookup-cache
   (unless (latex-babel-current-file)
     (user-error "Save the document to a file before weaving"))
   (let* ((evaluate (or evaluate latex-babel-weave-evaluate))
          (files (if (latex-babel-project-multi-file-p)
                     (latex-babel-project-files)
                   (list (latex-babel-current-file))))
          (project-files (and (cdr files) (mapcar #'file-truename files)))
          (latex-babel-active-master (and (cdr files) (car files)))
          (here (latex-babel-current-file))
          (buf (current-buffer))
          (all-warnings nil)
          (outs nil))
     (dolist (file files)
       (let ((out (latex-babel-woven-file-name file))
             (prefix (and (cdr files) (concat (file-name-nondirectory file) ", "))))
         (dolist (warning (if (latex-babel-same-file-p file here)
                              (with-current-buffer buf
                                (latex-babel--weave-to-file out evaluate project-files))
                            (latex-babel-with-file-buffer file
                              (latex-babel--weave-to-file out evaluate project-files))))
           (push (concat prefix warning) all-warnings))
         (push out outs)))
     (setq latex-babel-weave-warnings (nreverse all-warnings))
     (latex-babel--report-weave latex-babel-weave-warnings (reverse outs))
     (car (last outs)))))

;;;###autoload
(defun latex-babel-weave-file (file &optional evaluate)
  "Weave the LaTeX document FILE and return the woven file name.
With EVALUATE, run the blocks first."
  (with-current-buffer (latex-babel-find-file-plain (expand-file-name file))
    (latex-babel-weave evaluate)))

;;;###autoload
(defun latex-babel-weave-batch ()
  "Weave each file named on the command line, for use with --batch.
Blocks run first when the environment variable LATEX_BABEL_EVALUATE
is set to 1, and then confirmation prompts are turned off."
  (let ((evaluate (equal (getenv "LATEX_BABEL_EVALUATE") "1")))
    (when evaluate
      (setq latex-babel-confirm-evaluate nil))
    (while command-line-args-left
      (let ((file (pop command-line-args-left)))
        (message "latex-babel: weaving %s" file)
        (latex-babel-weave-file file evaluate)
        (dolist (w latex-babel-weave-warnings)
          (message "latex-babel warning: %s" w))))))

;;; Compiling

(defun latex-babel-latexmk-command-line (file)
  "Return the latexmk command that compiles the woven version of FILE.
The PDF keeps the name of FILE."
  (let ((woven (latex-babel-woven-file-name file)))
    (format "%s %s -jobname=%s %s"
            latex-babel-latexmk-command
            latex-babel-latexmk-options
            (shell-quote-argument (file-name-base file))
            (shell-quote-argument (file-name-nondirectory woven)))))

(defconst latex-babel--directory
  (file-name-directory (or load-file-name buffer-file-name default-directory))
  "The folder that holds latex-babel's files, including latex-babel.sty.")

(defun latex-babel-sty-file ()
  "Return the full name of the latex-babel.sty that ships with the package."
  (expand-file-name "latex-babel.sty" latex-babel--directory))

;;;###autoload
(defun latex-babel-copy-sty (dir)
  "Copy latex-babel.sty into DIR, by default the document's folder.
LaTeX then finds the style file when the document is compiled outside
Emacs, for example by AUCTeX or by latexmk on its own."
  (interactive
   (list (read-directory-name "Copy latex-babel.sty to: "
                              (and buffer-file-name
                                   (file-name-directory buffer-file-name)))))
  (let ((target (expand-file-name "latex-babel.sty" dir)))
    (copy-file (latex-babel-sty-file) target 1)
    (message "latex-babel: wrote %s" target)
    target))

(defun latex-babel--texinputs ()
  "Return a TEXINPUTS value with the package folder at the front.
The value ends with a path separator, which tells TeX to keep searching
its usual folders too."
  (let ((old (getenv "TEXINPUTS")))
    (concat (directory-file-name latex-babel--directory) path-separator
            (if (and old (not (string-empty-p old)))
                (string-remove-suffix path-separator old)
              "")
            (if (and old (not (string-empty-p old))) path-separator ""))))

;;;###autoload
(defun latex-babel-compile (&optional evaluate)
  "Weave the current document and compile it with latexmk.
With EVALUATE, or a prefix argument, run the blocks first.  LaTeX finds
latex-babel.sty in the package folder, so the document's folder does not
need its own copy.  From a chapter file, the main file is compiled."
  (interactive "P")
  (save-buffer)
  (latex-babel-weave evaluate)
  (let* ((master (or (latex-babel-master-file) buffer-file-name))
         (default-directory (file-name-directory master))
        (process-environment (cons (concat "TEXINPUTS=" (latex-babel--texinputs))
                                   process-environment)))
    (compile (latex-babel-latexmk-command-line master))))

;;; AUCTeX

(defun latex-babel--auctex-woven ()
  "Weave the current document for AUCTeX and return the woven file name."
  (save-buffer)
  (shell-quote-argument (file-name-nondirectory (latex-babel-weave))))

(defun latex-babel--auctex-jobname ()
  "Return the job name for AUCTeX, which is the document's base name."
  (shell-quote-argument (file-name-base (or (latex-babel-master-file) buffer-file-name))))

(defun latex-babel--auctex-options ()
  "Return `latex-babel-latexmk-options' for AUCTeX."
  latex-babel-latexmk-options)

;;;###autoload
(defun latex-babel-auctex-setup ()
  "Add a LaTeX-Babel command to AUCTeX's `TeX-command-master' menu.
The command weaves the document and runs latexmk on the woven file.
The PDF keeps the document's name, so AUCTeX's View command still
finds it.  Call this after AUCTeX is loaded, for example in
`LaTeX-mode-hook'."
  (interactive)
  (unless (boundp 'TeX-command-list)
    (user-error "AUCTeX is not loaded"))
  (dolist (entry '(("%(latex-babel-woven)" latex-babel--auctex-woven)
                   ("%(latex-babel-jobname)" latex-babel--auctex-jobname)
                   ("%(latex-babel-options)" latex-babel--auctex-options)))
    (unless (assoc (car entry) TeX-expand-list)
      (add-to-list 'TeX-expand-list entry t)))
  (unless (assoc "LaTeX-Babel" TeX-command-list)
    (add-to-list 'TeX-command-list
                 (list "LaTeX-Babel"
                       (concat latex-babel-latexmk-command
                               " %(latex-babel-options) -jobname=%(latex-babel-jobname)"
                               " %(latex-babel-woven)")
                       'TeX-run-TeX nil '(latex-mode LaTeX-mode)
                       :help "Weave with latex-babel, then run latexmk")
                 t)))

(provide 'latex-babel-weave)
;;; latex-babel-weave.el ends here
