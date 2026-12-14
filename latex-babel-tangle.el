;;; latex-babel-tangle.el --- Tangle and detangle LaTeX source blocks -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Blaine Mooers

;; Author: Blaine Mooers <blaine-mooers@ou.edu>
;; URL: https://github.com/MooersLab/latex-babel-el

;; This file is not part of GNU Emacs.
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Tangling copies the code out of the document into source files, the
;; way a cook copies recipes out of a cookbook onto separate cards.
;;
;;   %#+header: :tangle analysis.py
;;   \begin{minted}{python}
;;   ...
;;   \end{minted}
;;
;; `latex-babel-tangle' collects every block with a :tangle value other
;; than no, groups the blocks by target file, expands noweb references
;; when :noweb allows it while tangling, adds :var assignments, and
;; writes the files.  :tangle yes uses the document's name with the
;; language's file extension.
;;
;; With :comments link, each block is wrapped in two comment lines that
;; name the document and the block.  `latex-babel-detangle', run in a
;; tangled file, uses those lines to copy edited code back into the
;; document.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'ob-core)
(require 'ob-tangle)
(require 'org-src)
(require 'latex-babel-parse)
(require 'latex-babel-project)
(require 'latex-babel-noweb)

(declare-function latex-babel-process-params "latex-babel-exec" (block &optional extra-params))

(defcustom latex-babel-tangle-extensions
  '(("python" . "py") ("R" . "R") ("sh" . "sh") ("bash" . "sh") ("zsh" . "zsh")
    ("shell" . "sh") ("julia" . "jl") ("emacs-lisp" . "el") ("clojure" . "clj")
    ("C" . "c") ("C++" . "cpp") ("cpp" . "cpp") ("js" . "js") ("ruby" . "rb")
    ("perl" . "pl") ("lua" . "lua") ("haskell" . "hs") ("rust" . "rs")
    ("latex" . "tex") ("sql" . "sql") ("gnuplot" . "gp") ("octave" . "m")
    ("matlab" . "m") ("fortran" . "f90") ("java" . "java") ("scheme" . "scm"))
  "File extensions for :tangle yes, by language.
`org-babel-tangle-lang-exts' is consulted first."
  :type '(alist :key-type string :value-type string)
  :group 'latex-babel)

(defconst latex-babel--link-regexp
  "\\[latex-babel\\] \\(begin\\|end\\): \\(.+?\\) :: \\(.+?\\)[ \t]*\\(?:\\*/\\|-->\\)?[ \t]*$"
  "Regexp for a link comment line written by :comments link.
Group 1 is begin or end, group 2 the document file name, and group 3
the block, either its name or #N for the Nth block of the document.")

;;; Helpers

(defun latex-babel--tangle-extension (lang)
  "Return the file extension for LANG."
  (or (cdr (assoc lang org-babel-tangle-lang-exts))
      (cdr (assoc lang latex-babel-tangle-extensions))
      lang))

(defun latex-babel--comment-syntax (lang)
  "Return (START . END) comment delimiters for LANG.
Ask the language's major mode, as `org-src-get-lang-mode' finds it."
  (let ((mode (org-src-get-lang-mode lang)))
    (if (not (fboundp mode))
        (cons "#" "")
      (with-temp-buffer
        (delay-mode-hooks
          (condition-case nil (funcall mode) (error nil)))
        (cons (string-trim (or comment-start "#"))
              (string-trim (or comment-end "")))))))

(defun latex-babel--comment-line (lang text)
  "Return TEXT as one comment line in LANG."
  (pcase-let ((`(,start . ,end) (latex-babel--comment-syntax lang)))
    (concat start " " text (if (string-empty-p end) "" (concat " " end)))))

(defun latex-babel--block-id (block index)
  "Return the identifier of BLOCK for link comments.
INDEX is the position of BLOCK among all blocks, counting from 1."
  (or (latex-babel-block-name block) (format "#%d" index)))

(defun latex-babel--tangle-target (params lang)
  "Return the target file name for a block with PARAMS and LANG, or nil."
  (let ((tangle (cdr (assq :tangle params)))
        (base (if buffer-file-name
                  (file-name-sans-extension (file-name-nondirectory buffer-file-name))
                "latex-babel")))
    (cond
     ((or (null tangle) (member tangle '("no" ""))) nil)
     ((equal tangle "yes") (concat base "." (latex-babel--tangle-extension lang)))
     (t tangle))))

(defun latex-babel--tangle-body (block params)
  "Return the code of BLOCK as it should appear in a tangled file.
PARAMS are the processed parameters.  Noweb references expand when
:noweb allows it while tangling, and :var values become assignments
in the target language."
  (let* ((lang (latex-babel-block-lang block))
         (body (latex-babel-block-expanded-body block params :tangle))
         (expand-cmd (intern (concat "org-babel-expand-body:" lang)))
         (assign-cmd (intern (concat "org-babel-variable-assignments:" lang))))
    (cond
     ((assq :no-expand params) body)
     ((null (assq :var params)) body)
     ((fboundp expand-cmd) (funcall expand-cmd body params))
     (t (org-babel-expand-body:generic
         body params (and (fboundp assign-cmd) (funcall assign-cmd params)))))))

;;; Tangling

(defun latex-babel-tangle-collect (&optional only-file)
  "Return an alist of (FILE . ENTRIES) for every block to tangle.
Each entry is (BLOCK PARAMS INDEX).  With ONLY-FILE, keep only the
blocks whose target is that file."
  (let ((index 0)
        (table nil)
        (docdir (latex-babel-document-directory)))
    (latex-babel-map-src-blocks
     (lambda (block)
       (setq index (1+ index))
       (let ((lang (latex-babel-block-lang block)))
         (when lang
           (let* ((raw (latex-babel--block-params-raw block))
                  (target (latex-babel--tangle-target raw lang)))
             (when (and target (or (null only-file)
                                   (equal (expand-file-name target docdir)
                                          (expand-file-name only-file))))
               (let ((params (latex-babel-process-params block)))
                 (if (assoc target table)
                     (push (list block params index) (cdr (assoc target table)))
                   (push (list target (list block params index)) table)))))))))
    (mapcar (lambda (entry) (cons (car entry) (nreverse (cdr entry))))
            (nreverse table))))

(defvar latex-babel--no-shebang nil
  "Non-nil while tangled text is collected without its shebang line.")

(defun latex-babel--tangle-file-text (entries doc-name)
  "Return the text of one tangled file made from ENTRIES.
DOC-NAME is the document file name used in link comments."
  (let* ((first-params (nth 1 (car entries)))
         (shebang (cdr (assq :shebang first-params)))
         (parts nil))
    (dolist (entry entries)
      (pcase-let* ((`(,block ,params ,index) entry)
                   (lang (latex-babel-block-lang block))
                   (comments (or (cdr (assq :comments params)) "no"))
                   (padline (not (equal (cdr (assq :padline params)) "no")))
                   (body (latex-babel--tangle-body block params))
                   (id (latex-babel--block-id block index))
                   (link (member comments '("link" "yes" "both" "noweb"))))
        (push (concat
               (if (and padline parts) "\n" "")
               (if link
                   (concat (latex-babel--comment-line
                            lang (format "[latex-babel] begin: %s :: %s" doc-name id))
                           "\n")
                 "")
               body
               (if (string-suffix-p "\n" body) "" "\n")
               (if link
                   (concat (latex-babel--comment-line
                            lang (format "[latex-babel] end: %s :: %s" doc-name id))
                           "\n")
                 ""))
              parts)))
    (concat (if (and shebang (not (string-empty-p shebang)) (not latex-babel--no-shebang))
                (concat shebang "\n")
              "")
            (apply #'concat (nreverse parts)))))

(defun latex-babel--tangle-pieces (&optional only-file)
  "Return the tangled text of the current buffer, one piece per target.
Each piece is (FILE PARAMS TEXT), where FILE is the absolute target,
PARAMS are the first block's parameters, and TEXT has no shebang.
ONLY-FILE is as in `latex-babel-tangle-collect'."
  (let ((doc (latex-babel-current-file))
        (docdir (latex-babel-document-directory))
        (latex-babel--no-shebang t))
    (mapcar (lambda (group)
              (let ((file (expand-file-name (car group) docdir)))
                (list file (nth 1 (cadr group))
                      (latex-babel--tangle-file-text
                       (cdr group)
                       (if doc
                           (file-relative-name doc (file-name-directory file))
                         (buffer-name))))))
            (latex-babel-tangle-collect only-file))))

(defun latex-babel--write-tangled (pieces)
  "Write PIECES from `latex-babel--tangle-pieces' and return the files written.
Pieces with the same target are joined in order, with a blank line
between them unless the first block has :padline no."
  (let ((targets nil))
    (dolist (piece pieces)
      (let ((cell (assoc (car piece) targets)))
        (if cell
            (setcdr cell (append (cdr cell) (list piece)))
          (push (list (car piece) piece) targets))))
    (mapcar
     (lambda (target)
       (let* ((file (car target))
              (params (nth 1 (cadr target)))
              (shebang (cdr (assq :shebang params)))
              (sep (if (equal (cdr (assq :padline params)) "no") "" "\n"))
              (text (concat (if (and shebang (not (string-empty-p shebang)))
                                (concat shebang "\n")
                              "")
                            (mapconcat (lambda (p) (nth 2 p)) (cdr target) sep)))
              (dir (file-name-directory file)))
         (when (and dir (not (file-directory-p dir)))
           (if (equal (cdr (assq :mkdirp params)) "yes")
               (make-directory dir t)
             (user-error "Directory %s does not exist; add :mkdirp yes" dir)))
         (with-temp-file file (insert text))
         (let ((mode (cdr (assq :tangle-mode params))))
           (cond
            ((integerp mode) (set-file-modes file mode))
            ((and shebang (not (string-empty-p shebang)))
             (set-file-modes file (logior (file-modes file) #o111)))))
         file))
     (nreverse targets))))

(defun latex-babel--report-tangled (written)
  "Show a message that names the WRITTEN files."
  (message "latex-babel: tangled %d file%s%s" (length written)
           (if (= (length written) 1) "" "s")
           (if written (concat ": " (mapconcat #'file-name-nondirectory written ", ")) "")))

;;;###autoload
(defun latex-babel-tangle (&optional only-file)
  "Write every block that has a :tangle target to its file.
With a prefix argument, ask for ONLY-FILE and tangle only the blocks
that go to it.  Return the list of files written."
  (interactive
   (list (when current-prefix-arg
           (read-file-name "Tangle only to file: "))))
  (let ((written (latex-babel--write-tangled (latex-babel--tangle-pieces only-file))))
    (when (called-interactively-p 'interactive)
      (latex-babel--report-tangled written))
    written))

;;;###autoload
(defun latex-babel-tangle-project (&optional only-file)
  "Tangle every file of the document into the target files.
Blocks from different files that share a target are joined in
reading order, starting from the main file.  With a prefix argument,
ask for ONLY-FILE.  Return the list of files written."
  (interactive
   (list (when current-prefix-arg
           (read-file-name "Tangle only to file: "))))
  (let ((written (latex-babel--write-tangled
                  (apply #'append
                         (latex-babel-project-map
                          (lambda () (latex-babel--tangle-pieces only-file)))))))
    (when (called-interactively-p 'interactive)
      (latex-babel--report-tangled written))
    written))

;;;###autoload
(defun latex-babel-tangle-file (file)
  "Tangle the LaTeX document FILE and return the list of files written.
This is meant for batch use, for example from a Makefile that
runs Emacs with --batch and calls this function on doc.tex."
  (with-current-buffer (latex-babel-find-file-plain (expand-file-name file))
    (let ((default-directory (file-name-directory (expand-file-name file))))
      (latex-babel-tangle))))

;;; Detangling

(defun latex-babel--find-block-by-id (id)
  "Return the block in the current buffer that ID names, or nil.
ID is a block name or #N for the Nth block."
  (if (string-match "\\`#\\([0-9]+\\)\\'" id)
      (nth (1- (string-to-number (match-string 1 id)))
           (latex-babel-map-src-blocks #'identity))
    (cl-find id (latex-babel-map-src-blocks #'identity)
             :key #'latex-babel-block-name :test #'equal)))

(defun latex-babel--replace-block-body (block code)
  "Replace the body of BLOCK in the current buffer with CODE.
Keep the indentation that the first body line had."
  (let* ((indent (save-excursion
                   (goto-char (latex-babel-block-body-begin block))
                   (if (< (point) (latex-babel-block-body-end block))
                       (buffer-substring-no-properties
                        (point) (progn (skip-chars-forward " \t") (point)))
                     "")))
         (lines (split-string (string-remove-suffix "\n" code) "\n")))
    (save-excursion
      (delete-region (latex-babel-block-body-begin block)
                     (latex-babel-block-body-end block))
      (goto-char (latex-babel-block-body-begin block))
      (insert (mapconcat (lambda (l) (if (string-empty-p l) l (concat indent l)))
                         lines "\n")
              "\n"))))

;;;###autoload
(defun latex-babel-detangle ()
  "Copy code from the tangled file in the current buffer back into its document.
The file must have been tangled with :comments link.  Each block
between a begin and an end comment replaces the body of the block
that the comment names.  Return the number of blocks updated."
  (interactive)
  (let ((dir default-directory)
        (pieces nil))
    (save-excursion
      (goto-char (point-min))
      (while (re-search-forward latex-babel--link-regexp nil t)
        (when (equal (match-string 1) "begin")
          (let ((doc (match-string-no-properties 2))
                (id (match-string-no-properties 3))
                (start (line-beginning-position 2)))
            (unless (re-search-forward latex-babel--link-regexp nil t)
              (user-error "No end comment for block %s" id))
            (unless (and (equal (match-string 1) "end")
                         (equal (match-string 3) id))
              (user-error "Begin and end comments do not match for block %s" id))
            (push (list (expand-file-name doc dir) id
                        (buffer-substring-no-properties start (line-beginning-position)))
                  pieces)))))
    (setq pieces (nreverse pieces))
    (dolist (piece pieces)
      (pcase-let ((`(,doc ,id ,code) piece))
        (with-current-buffer (latex-babel-find-file-plain doc)
          (let ((block (or (latex-babel--find-block-by-id id)
                           (user-error "No block %s in %s" id doc))))
            (latex-babel--replace-block-body block code)))))
    (when (called-interactively-p 'interactive)
      (message "latex-babel: copied %d block%s back; save the document to keep them"
               (length pieces) (if (= (length pieces) 1) "" "s")))
    (length pieces)))

(provide 'latex-babel-tangle)
;;; latex-babel-tangle.el ends here
