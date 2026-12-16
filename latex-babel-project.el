;;; latex-babel-project.el --- Documents split over several LaTeX files -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Blaine Mooers

;; Author: Blaine Mooers <blaine-mooers@ou.edu>
;; URL: https://github.com/MooersLab/latex-babel-el

;; This file is not part of GNU Emacs.
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; A thesis or a book is often one main file that pulls in chapter
;; files with \input, \include or \subfile.  This file finds the main
;; file of a chapter and lists every file of the document in reading
;; order, so that running, weaving, tangling and :var lookups can treat
;; the whole document as one.
;;
;; Think of the main file as the table of contents of a binder: it
;; does not hold the chapters, but it says which ones belong to the
;; binder and in what order.
;;
;; The main file is found in this order:
;;   1. the buffer-local variable `TeX-master' when it names a file,
;;      as AUCTeX sets it;
;;   2. a "%!TEX root = main.tex" comment in the first lines;
;;   3. the file itself.

;;; Code:

(require 'cl-lib)
(require 'subr-x)

;; Every file of the package loads this one, directly or through
;; latex-babel-parse.el, so the customization group lives here.
(defgroup latex-babel nil
  "Org-babel style literate programming in LaTeX buffers."
  :group 'tex
  :prefix "latex-babel-")

(defvar TeX-master)

;;; Dynamic context
;;
;; A few variables carry facts about the command that is running from
;; the function that knows them to functions far below it.  Each is
;; bound with `let' (never set globally), so it is gone when the command
;; ends.  This list is the whole set; add a new one here, or better,
;; pass the value as an argument.
;;
;;   `latex-babel-active-master'      The main file while a command walks
;;                                    the files of a document.  Bound by
;;                                    execute-project, weave and
;;                                    `latex-babel-project-map'/-find; read
;;                                    by `latex-babel-master-file'.
;;   `latex-babel-source-file'        Buffer-local, not dynamic: the file a
;;                                    temporary buffer holds.  Set by
;;                                    `latex-babel-with-file-buffer' and
;;                                    weave; read by
;;                                    `latex-babel-current-file'.
;;   `latex-babel--lookup-cache'      The per-command cache (see below).
;;                                    Bound by
;;                                    `latex-babel-with-lookup-cache'.
;;   `latex-babel--document-directory' (latex-babel-exec.el) The folder of
;;                                    the document whose block is running,
;;                                    so a block reached through :var still
;;                                    writes :file results relative to the
;;                                    document that asked for it.  Bound by
;;                                    `latex-babel-execute-src-block'.
;;   `latex-babel--ref-stack' and     (latex-babel-ref.el and
;;   `latex-babel--noweb-stack'       latex-babel-noweb.el) The names being
;;                                    resolved, to report a circular
;;                                    reference instead of looping.
;;   `latex-babel--force-sync'        (latex-babel-exec.el) Non-nil makes
;;                                    a block with :async yes run in this
;;                                    Emacs, because the caller needs the
;;                                    result at once.  Bound by weave and
;;                                    execute-project.
;;   `*this*'                         (latex-babel-exec.el) The result
;;                                    that a :post block works on, as in
;;                                    Org.  Bound while the :post
;;                                    reference is resolved; read by
;;                                    `latex-babel-resolve-ref'.
;;
;; `latex-babel-weave-warnings' is not context: it is a report of the
;; last weave for the user to read.

(defvar latex-babel-active-master nil
  "While latex-babel works through the files of a document, its main file.
A chapter file without a %!TEX root comment then still knows the main
file it belongs to.  Bind it with `let'; see \"Dynamic context\" in
latex-babel-project.el.")

(defvar-local latex-babel-source-file nil
  "In a temporary buffer that holds a file of the document, that file.
`latex-babel-current-file' returns it when the buffer visits no file.")

(defcustom latex-babel-project-lookup t
  "Whether :var and noweb references look in the other files of the document.
When non-nil, a name that is not found in the current file is looked
up in the main file and every file it includes."
  :type 'boolean
  :group 'latex-babel)

(defcustom latex-babel-include-commands '("input" "include" "subfile")
  "LaTeX commands whose argument names a file of the same document."
  :type '(repeat string)
  :group 'latex-babel)

;;; Lookup cache

;; One command can look at the same chapter file hundreds of times: once
;; per block for the main file's %#+PROPERTY lines, and once per noweb
;; or :var reference for the list of files.  The cache keeps what was
;; read from disk for the length of one command, like keeping a book
;; open on the desk instead of fetching it from the shelf each time.
;;
;; Every entry is keyed by the file's modification time and size, or,
;; for a file open in a buffer, by that buffer's edit counter.  A file
;; that changes during the command therefore gets a new key and is
;; read again, so the cache never serves old text.

(defvar latex-babel--lookup-cache nil
  "Hash table of file text and lookups for the command that is running.
nil outside `latex-babel-with-lookup-cache', which turns caching off.")

(defmacro latex-babel-with-lookup-cache (&rest body)
  "Run BODY with the multi-file lookup cache on.
An enclosing call's cache is reused, so nested commands share it.
The cache is dropped when the outermost BODY returns."
  (declare (indent 0) (debug t))
  `(let ((latex-babel--lookup-cache
          (or latex-babel--lookup-cache (make-hash-table :test #'equal))))
     ,@body))

(defun latex-babel-cached (key fn)
  "Return the cached value for KEY, calling FN to make it on a miss.
Without an active cache, just call FN."
  (if (not latex-babel--lookup-cache)
      (funcall fn)
    (let ((hit (gethash key latex-babel--lookup-cache 'latex-babel--miss)))
      (if (eq hit 'latex-babel--miss)
          (puthash key (funcall fn) latex-babel--lookup-cache)
        hit))))

(defun latex-babel-file-version (file)
  "Return a stamp of FILE that is new whenever its text may differ.
For a file open in a buffer it is that buffer's edit counter;
otherwise the file's modification time and size on disk."
  (let ((buf (find-buffer-visiting file)))
    (if buf
        (list 'buffer buf (buffer-chars-modified-tick buf))
      (let ((attrs (file-attributes file)))
        (list 'disk
              (and attrs (file-attribute-modification-time attrs))
              (and attrs (file-attribute-size attrs)))))))

(defun latex-babel--truename (file)
  "Return `file-truename' of FILE, cached for one command.
Resolving links touches the disk, and a large document asks for the
same few names thousands of times."
  (latex-babel-cached (list 'truename file) (lambda () (file-truename file))))

(defun latex-babel--file-text (file)
  "Return the text of FILE as stored on disk, cached for one command."
  (latex-babel-cached
   (list 'text (expand-file-name file) (latex-babel-file-version file))
   (lambda ()
     (with-temp-buffer
       (insert-file-contents file)
       (buffer-substring-no-properties (point-min) (point-max))))))

(defun latex-babel--root-comment ()
  "Return the file named by a %!TEX root comment, or nil."
  (save-excursion
    (save-restriction
      (widen)
      (goto-char (point-min))
      (let ((case-fold-search t)
            (limit (save-excursion (forward-line 20) (point))))
        (when (re-search-forward "^%[ \t]*!TEX[ \t]+root[ \t]*=[ \t]*\\(.+?\\)[ \t]*$" limit t)
          (match-string-no-properties 1))))))

(defun latex-babel-current-file ()
  "Return the file held in the current buffer, or nil."
  (or buffer-file-name latex-babel-source-file))

(defun latex-babel-master-file (&optional file)
  "Return the absolute name of the main file of the document.
FILE defaults to the current buffer's file.  Return nil when the
buffer has no file and names no main file.  The main file is found
from the buffer-local `TeX-master', from a %!TEX root comment in the
first lines, or is the file itself."
  (if (and (null file) latex-babel-active-master)
      latex-babel-active-master
    (latex-babel--find-master (or file (latex-babel-current-file)))))

(defun latex-babel--find-master (file)
  "Return the main file for FILE, as described in `latex-babel-master-file'."
  (let* ((file file)
         (dir (if file (file-name-directory file) default-directory))
         (master (cond
                  ((and (boundp 'TeX-master) (stringp TeX-master))
                   TeX-master)
                  ((latex-babel--root-comment))
                  (t file))))
    (when master
      (let ((full (expand-file-name master dir)))
        (if (and (not (file-exists-p full))
                 (not (string-suffix-p ".tex" full))
                 (file-exists-p (concat full ".tex")))
            (concat full ".tex")
          full)))))

(defun latex-babel-resolve-include (name dir)
  "Return the absolute file name LaTeX would read for NAME in DIR.
Like LaTeX, add .tex when NAME has no extension."
  (let ((full (expand-file-name name dir)))
    (if (and (member (file-name-extension full) '(nil ""))
             (not (file-exists-p full)))
        (concat full ".tex")
      full)))

(defun latex-babel-include-regexp ()
  "Return a regexp for an include command such as \\input{chapter1}.
The commands come from `latex-babel-include-commands'.  Group 1 is
the file name between the braces."
  (concat "\\\\\\(?:" (regexp-opt latex-babel-include-commands) "\\)"
          "[ \t]*{\\([^}\n]+\\)}"))

(defun latex-babel-commented-out-p (pos)
  "Return non-nil when an unescaped % comes before POS on its line.
Such text is a LaTeX comment, so a command there does nothing."
  (save-excursion
    (goto-char pos)
    (re-search-backward "\\(?:^\\|[^\\]\\)%" (line-beginning-position) t)))

(defun latex-babel-included-files-in-buffer ()
  "Return the names written in include commands of the current buffer.
Commands inside comments are skipped.  Names come in buffer order."
  (let ((re (latex-babel-include-regexp))
        (case-fold-search nil)
        names)
    (save-excursion
      (save-restriction
        (widen)
        (goto-char (point-min))
        (while (re-search-forward re nil t)
          (unless (latex-babel-commented-out-p (match-beginning 0))
            (push (string-trim (match-string-no-properties 1)) names)))))
    (nreverse names)))

(defun latex-babel--file-includes (file dir)
  "Return the absolute names of the files that FILE includes.
Names are read relative to DIR, the main file's folder, because LaTeX
reads every file of a document from the folder where it runs."
  (latex-babel-cached
   (list 'includes (expand-file-name file) dir (latex-babel-file-version file))
   (lambda ()
     (let ((buf (find-buffer-visiting file)))
       (mapcar (lambda (n) (latex-babel-resolve-include n dir))
               (if buf
                   (with-current-buffer buf (latex-babel-included-files-in-buffer))
                 (with-temp-buffer
                   (insert (latex-babel--file-text file))
                   (latex-babel-included-files-in-buffer))))))))

(defun latex-babel-project-files (&optional master)
  "Return every file of the document whose main file is MASTER.
MASTER defaults to `latex-babel-master-file'.  The list starts with
MASTER and follows include commands depth first, in reading order.
Missing files are left out, and a file that includes itself, directly
or through others, is listed once."
  (let* ((master (or master (latex-babel-master-file)
                     (user-error "The buffer has no file")))
         (dir (file-name-directory master))
         (seen nil)
         (out nil))
    (cl-labels ((walk (file)
                  (let ((key (latex-babel--truename file)))
                    (when (and (file-readable-p file) (not (member key seen)))
                      (push key seen)
                      (push file out)
                      (dolist (child (latex-babel--file-includes file dir))
                        (walk child))))))
      (walk master))
    (nreverse out)))

(defmacro latex-babel-with-file-buffer (file &rest body)
  "Run BODY in a buffer holding FILE.
Use the buffer that visits FILE when there is one, so unsaved edits
count; otherwise read FILE into a temporary buffer without running any
major mode.  Changes to a temporary buffer are not saved."
  (declare (indent 1) (debug t))
  (let ((f (make-symbol "file"))
        (b (make-symbol "buf")))
    `(let* ((,f ,file)
            (,b (find-buffer-visiting ,f)))
       (if ,b
           (with-current-buffer ,b ,@body)
         (with-temp-buffer
           (insert (latex-babel--file-text ,f))
           (setq default-directory (file-name-directory ,f))
           (setq latex-babel-source-file ,f)
           ,@body)))))

(defun latex-babel-document-directory ()
  "Return the folder that relative file names of the document start from.
This is the main file's folder, because LaTeX reads every file of the
document from there.  Code runs there, :file results are written
relative to it, and relative :tangle targets start there.  A buffer
without a file uses `default-directory'."
  (let ((master (and latex-babel-project-lookup (latex-babel-master-file))))
    (if master
        (file-name-directory master)
      default-directory)))

;;;###autoload
(defun latex-babel-find-master-file ()
  "Visit the main file of the document."
  (interactive)
  (let ((master (or (latex-babel-master-file) (user-error "The buffer has no file"))))
    (unless (file-exists-p master)
      (user-error "The main file %s does not exist" master))
    (find-file master)))

(defun latex-babel-same-file-p (a b)
  "Return non-nil when file names A and B name the same file."
  (and a b (equal (latex-babel--truename a) (latex-babel--truename b))))

(defun latex-babel-project-multi-file-p ()
  "Return non-nil when the current buffer belongs to a document of several files."
  (and latex-babel-project-lookup
       (latex-babel-current-file)
       (cdr (latex-babel-project-files))
       t))

(defun latex-babel-project-map (fn)
  "Call FN in a buffer for each file of the document, in reading order.
The current file uses the current buffer, so a copy made for weaving
or an unsaved edit is what FN sees.  Return the list of FN's values.
In a document of one file, call FN once in the current buffer."
  (if (not (latex-babel-project-multi-file-p))
      (list (funcall fn))
    (let* ((here (latex-babel-current-file))
           (buf (current-buffer))
           (latex-babel-active-master (latex-babel-master-file)))
      (mapcar (lambda (file)
                (if (latex-babel-same-file-p file here)
                    (with-current-buffer buf (funcall fn))
                  (latex-babel-with-file-buffer file (funcall fn))))
              (latex-babel-project-files)))))

(defun latex-babel-project-find (fn)
  "Return the first non-nil value of FN, trying the current buffer first.
Then try the other files of the document in reading order."
  (or (funcall fn)
      (when (latex-babel-project-multi-file-p)
        (let* ((here (latex-babel-current-file))
               (latex-babel-active-master (latex-babel-master-file)))
          (cl-some (lambda (file)
                     (unless (latex-babel-same-file-p file here)
                       (latex-babel-with-file-buffer file (funcall fn))))
                   (latex-babel-project-files))))))

(provide 'latex-babel-project)
;;; latex-babel-project.el ends here
