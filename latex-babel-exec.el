;;; latex-babel-exec.el --- Run LaTeX source blocks with org-babel backends -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Blaine Mooers

;; Author: Blaine Mooers <blaine-mooers@ou.edu>
;; URL: https://github.com/MooersLab/latex-babel-el

;; This file is not part of GNU Emacs.
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; This file is the "chef" of latex-babel.  It turns a parsed block into
;; the parameter list that org-babel expects, asks the user before
;; running code, calls `org-babel-execute:LANG', and writes the answer
;; below the block in LaTeX syntax.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'ob-core)
;; Several backends (ob-R among them) read results with org-table
;; functions and expect Org to be loaded already.
(require 'org-table)

(declare-function org-mode "org" ())
(require 'latex-babel-parse)
(require 'latex-babel-project)
(require 'latex-babel-ref)
(require 'latex-babel-results)
(require 'latex-babel-cache)
(require 'latex-babel-noweb)
(require 'latex-babel-inline)
(require 'latex-babel-call)
(require 'latex-babel-async)

(defcustom latex-babel-confirm-evaluate t
  "Whether to ask before a source block runs.
t means always ask, nil means never ask.  A function is called with
two arguments, the language and the body, and should return non-nil
when the user must be asked."
  :type '(choice (const :tag "Always ask" t)
                 (const :tag "Never ask" nil)
                 (function :tag "Decide with a function"))
  :group 'latex-babel)

(defvar org-babel-current-src-block-location)
(defvar *this*)
(defvar org-babel-prompt-command)
(defvar org-babel-shell-set-prompt-commands)

(defconst latex-babel--shell-names
  '("sh" "bash" "zsh" "fish" "dash" "ksh" "csh" "ash" "mksh" "posh" "shell")
  "Languages that ob-shell runs.")

;;; Finding the language backend

(defun latex-babel--executor (lang)
  "Return the org-babel execute function for LANG.
Load the matching ob- library when it is not loaded yet.  Signal a
user error when no backend exists."
  (let ((fn (intern (concat "org-babel-execute:" lang))))
    (unless (fboundp fn)
      (or (require (intern (concat "ob-" lang)) nil t)
          (and (member lang latex-babel--shell-names)
               (require 'ob-shell nil t))))
    (unless (fboundp fn)
      (user-error "No org-babel backend for %s.  Is ob-%s installed?" lang lang))
    fn))

;;; Header arguments

(defun latex-babel-process-params (block &optional extra-params)
  "Return the processed org-babel parameters for BLOCK.
Start from `latex-babel-block-raw-params' with EXTRA-PARAMS, resolve
:var references in the document, and then run
`org-babel-process-params'."
  (org-babel-process-params
   (latex-babel-resolve-vars (latex-babel-block-raw-params block extra-params))))

(defun latex-babel-block-info (block params)
  "Return an org-babel info list for BLOCK with processed PARAMS.
The list has the same shape as `org-babel-get-src-block-info'
returns, so that ob-core helpers can read it."
  (list (latex-babel-block-lang block)
        (latex-babel-block-body block)
        params
        ""
        (latex-babel-block-name block)
        (latex-babel-block-begin block)
        nil))

;;; Safety

(defun latex-babel--check-eval (block params)
  "Signal a user error unless BLOCK with PARAMS may run now."
  (let ((eval-arg (cdr (assq :eval params)))
        (lang (latex-babel-block-lang block))
        (body (latex-babel-block-body block)))
    (unless (latex-babel-eval-allowed-p params :eval)
      (user-error "Evaluation of this block is disabled by :eval %s" eval-arg))
    (let ((ask (or (member eval-arg '("query" "query-export"))
                   (if (functionp latex-babel-confirm-evaluate)
                       (funcall latex-babel-confirm-evaluate lang body)
                     latex-babel-confirm-evaluate))))
      (when (and ask
                 (not (yes-or-no-p
                       (format "Evaluate this %s block%s? " lang
                               (let ((name (latex-babel-block-name block)))
                                 (if name (format " (%s)" name) ""))))))
        (user-error "Evaluation cancelled")))))

;;; Running

(defun latex-babel--block-or-error (block)
  "Return BLOCK, or the block at point, or signal a user error."
  (or block (latex-babel-block-at-point)
      (user-error "No source block at point")))

(defcustom latex-babel-org-buffer-languages "\\`jupyter\\(?:-\\|\\'\\)"
  "Regexp for languages whose blocks run inside a temporary Org buffer.
Some backends, such as emacs-jupyter's jupyter and jupyter-LANG,
work only in an Org buffer and return their results as Org text.
latex-babel copies such a block into a hidden Org buffer, runs it
there synchronously with :async no, and writes the Org text it gets
back into a minted org block (see `latex-babel-org-results-environment')."
  :type 'regexp
  :group 'latex-babel)

(defun latex-babel-org-buffer-language-p (lang)
  "Return non-nil when blocks in LANG run inside a temporary Org buffer."
  (and lang latex-babel-org-buffer-languages
       (string-match-p latex-babel-org-buffer-languages lang)))

(defun latex-babel--org-buffer-params (params)
  "Return PARAMS to hand to `org-babel-execute-src-block' in an Org buffer.
:var values are already resolved, noweb references are already
expanded, and the run is synchronous."
  (append (list (cons :async "no") (cons :noweb "no") (cons :cache "no"))
          (cl-remove-if (lambda (p)
                          (memq (car p) '(:result-params :result-type :async :noweb :cache
                                                         :colname-names :rowname-names
                                                         ;; latex-babel applies these two itself.
                                                         :post :wrap)))
                        params)))

(defun latex-babel--run-in-org-buffer (block params)
  "Run BLOCK with PARAMS inside a temporary Org buffer.
Return the results as the Org text that Org would insert, or nil
when the block produced none."
  (let ((lang (latex-babel-block-lang block))
        (body (latex-babel-block-expanded-body block params :eval))
        (dir (latex-babel-document-directory)))
    (with-temp-buffer
      (setq default-directory dir)
      (delay-mode-hooks (org-mode))
      (insert "#+begin_src " lang "\n" body "\n#+end_src\n")
      (goto-char (point-min))
      (let ((org-confirm-babel-evaluate nil))
        (org-babel-execute-src-block nil nil (latex-babel--org-buffer-params params)))
      (goto-char (point-min))
      (let ((pos (org-babel-where-is-src-block-result)))
        (when pos
          ;; Nothing follows the block in this buffer, so everything after
          ;; the #+RESULTS: line is results, even raw text whose end Org
          ;; itself could not tell.
          (goto-char pos)
          (forward-line 1)
          (string-trim-right
           (buffer-substring-no-properties (point) (point-max))))))))

(defun latex-babel--run (block params)
  "Run BLOCK with processed PARAMS and return the raw result.
Blocks in `latex-babel-org-buffer-languages' run in a temporary Org
buffer and return Org text; the rest run directly.  A :post header
argument then passes the result through another block."
  (latex-babel--post-process
   (if (latex-babel-org-buffer-language-p (latex-babel-block-lang block))
       (latex-babel--run-in-org-buffer block params)
     (latex-babel--run-direct block params))
   params))

(defun latex-babel--post-process (result params)
  "Return RESULT passed through the :post block named in PARAMS.
Without :post, return RESULT unchanged.  As in Org, the :post value
is a reference such as \"round(x=*this*, digits=2)\": the named
block runs with *this* standing for RESULT, through the same :var
machinery as any other reference, and its value becomes the result.
Like a darkroom print that goes through one more bath before it is
hung up, the result is finished by a second block."
  (let ((post (cdr (assq :post params))))
    (if (not (and (stringp post) (not (string-blank-p post))))
        result
      (let ((*this* result))
        (latex-babel-resolve-ref post)))))

(defun latex-babel--run-directory (params)
  "Return the folder in which to run a block with PARAMS.
That is the document's folder, or the :dir folder relative to it."
  (let ((dir (cdr (assq :dir params)))
        (default-directory (latex-babel-document-directory)))
    (if (and (stringp dir) (not (string-empty-p dir)))
        (file-name-as-directory (expand-file-name dir))
      default-directory)))

(defun latex-babel--run-direct (block params)
  "Run BLOCK with PARAMS through its org-babel backend in this buffer.
Handle :dir, the vector and table wrapping of single values, and
:file output in the same way as `org-babel-execute-src-block'."
  (let* ((lang (or (latex-babel-block-lang block)
                   (user-error "Cannot tell the language; add %%#+header: :lang LANG")))
         (fn (latex-babel--executor lang))
         (default-directory (latex-babel--run-directory params))
         (org-babel-current-src-block-location
          (and (latex-babel-block-begin block)
               (copy-marker (latex-babel-block-begin block)))))
    (latex-babel--finish-direct
     (funcall fn (latex-babel-block-expanded-body block params :eval) params)
     params)))

(defun latex-babel--finish-direct (result params)
  "Return the backend's RESULT as a block with PARAMS reports it.
Wrap a single value for :results vector or table, and write a :file
result and return its name.  Call this with `default-directory' set
to the folder the block ran in."
  (let ((rp (cdr (assq :result-params params))))
    (when (and (eq (cdr (assq :result-type params)) 'value)
               (or (member "vector" rp) (member "table" rp))
               (not (listp result)))
      (setq result (list (list result))))
    (let ((file (and (member "file" rp) (cdr (assq :file params)))))
      (when file
        (when (and result (not (or (member "link" rp) (member "graphics" rp))))
          (with-temp-file file
            (insert (org-babel-format-result result (cdr (assq :sep params))))))
        (latex-babel--set-file-mode file (cdr (assq :file-mode params)))
        (setq result (file-relative-name (expand-file-name file)
                                         (latex-babel--document-directory)))))
    result))

(defun latex-babel-file-mode-value (mode)
  "Return the file mode that the :file-mode value MODE gives, or nil.
MODE may be an integer, as from \":file-mode (identity #o755)\", or
an octal string such as \"o755\" or \"#o755\".  Org reads a bare
755 as the decimal number 755, which is no file mode at all, so a
number above #o777 whose digits are all octal is read as octal."
  (cond ((and (integerp mode) (> mode #o777)
              (string-match-p "\\`[0-7]+\\'" (number-to-string mode)))
         (string-to-number (number-to-string mode) 8))
        ((integerp mode) mode)
        ((and (stringp mode)
              (string-match "\\`[ \t]*#?[oO]?\\([0-7]+\\)[ \t]*\\'" mode))
         (string-to-number (match-string 1 mode) 8))
        ((null mode) nil)
        (t (user-error "Cannot read :file-mode %s; use an octal number such as 755" mode))))

(defun latex-babel--set-file-mode (file mode)
  "Give FILE the permissions in the :file-mode value MODE, if any."
  (let ((m (latex-babel-file-mode-value mode)))
    (when (and m (file-exists-p file))
      (set-file-modes file m))))

(defvar latex-babel--document-directory nil
  "Directory of the LaTeX document whose block is running.
`latex-babel-execute-src-block' binds it, so a block that runs because
another block named it with :var still writes :file results relative
to the document that asked.  See \"Dynamic context\" in
latex-babel-project.el.")

(defun latex-babel--document-directory ()
  "Return the directory that file results are relative to."
  (or latex-babel--document-directory default-directory))

(defun latex-babel--prepare-params (block extra-params)
  "Return processed parameters for BLOCK with EXTRA-PARAMS.
Turn a :file extension into a file name as Org does.  For a language
in `latex-babel-org-buffer-languages', mark the results as Org text."
  (let ((params (latex-babel-process-params block extra-params)))
    (when (member "file" (cdr (assq :result-params params)))
      (org-babel-generate-file-param (latex-babel-block-name block) params))
    (when (latex-babel-org-buffer-language-p (latex-babel-block-lang block))
      ;; The results come back as Org text; show them in a minted org block.
      (setf (alist-get :result-params params)
            (cons "org" (remove "org" (alist-get :result-params params)))))
    params))

(cl-defstruct (latex-babel-outcome (:constructor latex-babel-outcome--create)
                                   (:copier nil))
  "What `latex-babel-evaluate' found or got for one block."
  value    ; the raw result, or the value read back from stored results
  params   ; the processed header arguments, which say how to write VALUE
  hash     ; the cache hash for the %#+RESULTS line, or nil
  cached)  ; non-nil when VALUE came from stored results, without a run

(defun latex-babel--run-for-outcome (block params _hash)
  "Run BLOCK with PARAMS; the default runner of `latex-babel-evaluate'."
  (latex-babel--run block params))

(cl-defun latex-babel-evaluate (block &key extra-params context results-block
                                      results-buffer force
                                      (runner #'latex-babel--run-for-outcome))
  "Prepare, check and run BLOCK, and return a `latex-babel-outcome'.
Every command that runs a block goes through here, so header
arguments, :eval and the cache work the same way for all of them,
the way every sample in a lab goes through the same intake log:

1. Merge and process the header arguments, with EXTRA-PARAMS
   strongest.
2. With CONTEXT, :eval or :export, return nil when the block's :eval
   value turns it off in that context.
3. With :cache yes and a RESULTS-BLOCK, whose %#+RESULTS line holds
   the stored hash, return the stored value when the hash still
   matches, unless FORCE.  RESULTS-BLOCK is the block itself for a
   source block, or the CALL line for a call; RESULTS-BUFFER is the
   buffer it is in, by default the current one.  Without a
   RESULTS-BLOCK there is no cache.
4. Check :eval and ask for confirmation, see `latex-babel--check-eval'.
5. Call RUNNER with the block, the parameters and the hash, and keep
   what it returns as the value."
  (let ((params (latex-babel--prepare-params block extra-params)))
    (unless (and context (not (latex-babel-eval-allowed-p params context)))
      (let* ((hash (and results-block
                        (latex-babel-cache-p params)
                        (latex-babel-block-hash
                         block params
                         (latex-babel-block-expanded-body block params :eval))))
             (hit (and hash (not force)
                       (with-current-buffer (or results-buffer (current-buffer))
                         (latex-babel-cache-hit results-block params hash)))))
        (if hit
            (latex-babel-outcome--create :value (cdr hit) :params params
                                         :hash hash :cached t)
          (latex-babel--check-eval block params)
          (latex-babel-outcome--create :value (funcall runner block params hash)
                                       :params params :hash hash))))))

(defun latex-babel-evaluate-block (block &optional extra-params)
  "Run BLOCK with EXTRA-PARAMS and return its value without inserting it.
This is what a :var reference to a named block uses.  With
:cache yes and stored results whose hash still matches, return the
stored results without running the code."
  (latex-babel-outcome-value
   (latex-babel-evaluate block
                         :extra-params extra-params
                         ;; A Library of Babel block has no place in a
                         ;; buffer to keep results in, so it is never cached.
                         :results-block (and (latex-babel-block-begin block) block))))

;;;###autoload
(defun latex-babel-execute-src-block (&optional block force)
  "Run the source BLOCK at point and insert its results below it.
Return the result value.  With :cache yes, skip the run when the
stored results still match the code and its inputs.  FORCE, or a
prefix argument when called interactively, runs the block even
when the cache matches."
  (interactive (list nil current-prefix-arg))
  (latex-babel-with-lookup-cache
   (let* ((block (latex-babel--block-or-error block))
          (latex-babel--document-directory (latex-babel-document-directory))
          (started nil)
          (outcome (latex-babel-evaluate
                    block :results-block block :force force
                    :runner (lambda (block params hash)
                              (if (latex-babel--async-p block params)
                                  (progn (latex-babel--start-async block params hash)
                                         (setq started t)
                                         nil)
                                (latex-babel--run block params))))))
     (cond
      ((latex-babel-outcome-cached outcome)
       (message "latex-babel: results are up to date (cached)")
       (latex-babel-outcome-value outcome))
      (started nil)
      (t
       (prog1 (latex-babel-insert-result (latex-babel-outcome-value outcome)
                                         (latex-babel-outcome-params outcome)
                                         block
                                         (latex-babel-outcome-hash outcome))
         (message "latex-babel: %s block finished"
                  (latex-babel-block-lang block))))))))

;;; Asynchronous blocks

(defvar latex-babel--force-sync nil
  "Non-nil makes :async blocks run synchronously.
Weaving and `latex-babel-execute-project' bind it, because they need
every result before they write or close a file.  See \"Dynamic
context\" in latex-babel-project.el.")

(defconst latex-babel--async-placeholder "latex-babel: running asynchronously"
  "Text that stands in the results of an :async block while it runs.")

(defun latex-babel--async-p (block params)
  "Return non-nil when BLOCK with processed PARAMS should run asynchronously.
That needs :async yes and a block that can run in a child Emacs:
one without a :session, whose language does not run in an Org
buffer, and whose header arguments can be passed on as text.  When
:async yes cannot be honored, say so and return nil."
  (let ((async (cdr (assq :async params)))
        (session (cdr (assq :session params))))
    (when (and (member (format "%s" async) '("yes" "t"))
               (not latex-babel--force-sync))
      (let ((why (cond
                  ((latex-babel-org-buffer-language-p (latex-babel-block-lang block))
                   "the language runs in an Org buffer")
                  ((and session (not (equal session "none")))
                   "a :session lives in this Emacs")
                  ((not (latex-babel--printable-p params))
                   "its header arguments cannot be passed to a child Emacs"))))
        (if why
            (progn (message "latex-babel: running this block synchronously, because %s" why)
                   nil)
          t)))))

(defun latex-babel-async-child-run (lang body params dir)
  "Run BODY in LANG with PARAMS in folder DIR and return the raw result.
The child Emacs of an :async block calls this."
  (let ((default-directory dir))
    (funcall (latex-babel--executor lang) body params)))

(defun latex-babel--async-placeholder-p (block)
  "Return non-nil when BLOCK's results are still an :async placeholder."
  (let ((region (latex-babel-result-region block)))
    (and region
         (string-search latex-babel--async-placeholder
                        (buffer-substring-no-properties (car region) (cdr region))))))

(defun latex-babel--async-restore (block old)
  "Put the results text OLD back in place of BLOCK's placeholder.
OLD is the text of the earlier results, from the %#+RESULTS: line
on, or nil when the block had none; then the placeholder is removed."
  (when (latex-babel--async-placeholder-p block)
    (if (null old)
        (latex-babel-remove-result block)
      (let ((region (latex-babel-result-region block)))
        (save-excursion
          (goto-char (car region))
          (delete-region (car region) (cdr region))
          (insert old))))))

(defun latex-babel--start-async (block params hash)
  "Start BLOCK with processed PARAMS in a child Emacs.
Write a placeholder in its results now, unless :results append or
prepend keeps the old results, and write the results when the child
is done.  When the child fails or is cancelled, put the earlier
results back.  HASH is the cache hash for the %#+RESULTS line, or nil."
  (let* ((rp (cdr (assq :result-params params)))
         (old (let ((region (latex-babel-result-region block)))
                (and region (buffer-substring-no-properties (car region) (cdr region)))))
         (buf (current-buffer))
         (marker (copy-marker (latex-babel-block-begin block)))
         (docdir latex-babel--document-directory)
         (rundir (latex-babel--run-directory params))
         (lang (latex-babel-block-lang block))
         (body (latex-babel-block-expanded-body block params :eval)))
    (latex-babel--executor lang)
    (unless (or (member "append" rp) (member "prepend" rp)
                (member "silent" rp) (member "none" rp))
      (latex-babel-insert-result latex-babel--async-placeholder
                                 '((:result-params "replace" "verbatim"))
                                 block))
    (latex-babel-async-start
     `(latex-babel-async-child-run ,lang ,body ',params ,rundir)
     (lambda (status value)
       (if (not (buffer-live-p buf))
           (set-marker marker nil)
         (with-current-buffer buf
           (unwind-protect
               (let ((block (save-excursion
                              (goto-char marker)
                              (end-of-line)
                              (latex-babel-block-at-point))))
                 (cond
                  ((or (null block) (/= (latex-babel-block-begin block) marker))
                   (message "latex-babel: the %s block that ran asynchronously is gone" lang))
                  ((eq status 'ok)
                   (latex-babel-with-lookup-cache
                    (let* ((latex-babel--document-directory docdir)
                           (result (let ((default-directory rundir))
                                     (latex-babel--finish-direct value params)))
                           (result (latex-babel--post-process result params)))
                      (latex-babel-insert-result result params block hash)
                      (message "latex-babel: %s block finished asynchronously" lang))))
                  (t
                   (latex-babel--async-restore block old)
                   (message "latex-babel: %s block failed: %s" lang value))))
             (set-marker marker nil)))))
     rundir)
    (message "latex-babel: %s block started asynchronously" lang)))

;;; CALL lines and named calls

(defun latex-babel-run-named (name extra-params &optional context results-block)
  "Run the source block called NAME with EXTRA-PARAMS.
Return a `latex-babel-outcome', whose params decide how its value is
written.  The block may be in another file of the document.  With
CONTEXT, :eval or :export, return nil instead of running when the
block's :eval value turns it off in that context; without it, signal
a user error then.  RESULTS-BLOCK, in the current buffer, is where
stored results for :cache yes are; see `latex-babel-evaluate'."
  (let ((results-buffer (current-buffer)))
    (latex-babel-with-named-block
     name
     (lambda (block)
       (latex-babel-evaluate block :extra-params extra-params :context context
                             :results-block results-block
                             :results-buffer results-buffer)))))

;;;###autoload
(defun latex-babel-execute-call-line (&optional call context)
  "Run the %#+CALL: line CALL at point and insert its results below it.
Return the value.  The named block runs with the call's header
arguments and arguments, and the results get a %#+RESULTS: line of
their own named after the call, such as square(x=4).  With :cache
yes, that line keeps the hash, and the block does not run again while
the hash matches.  CONTEXT is as in `latex-babel-run-named'; when the
block may not run there, do nothing and return nil."
  (interactive)
  (latex-babel-with-lookup-cache
   (let* ((call (or call (latex-babel-call-at-point)
                    (user-error "No %%#+CALL: line at point")))
          (latex-babel--document-directory (latex-babel-document-directory))
          (results-block (latex-babel-call-to-block call))
          (outcome (latex-babel-run-named (latex-babel-call-name call)
                                          (latex-babel-call-extra-params call)
                                          context results-block)))
     (cond
      ((null outcome) nil)
      ((latex-babel-outcome-cached outcome)
       (message "latex-babel: results of %s are up to date (cached)"
                (latex-babel-call-string call))
       (latex-babel-outcome-value outcome))
      (t
       (prog1 (latex-babel-insert-result (latex-babel-outcome-value outcome)
                                         (latex-babel-outcome-params outcome)
                                         results-block
                                         (latex-babel-outcome-hash outcome))
         (message "latex-babel: %s finished" (latex-babel-call-string call))))))))

;;; Inline calls

(defun latex-babel--run-inline-code (call &optional context)
  "Run the \\lbinline CALL and return a `latex-babel-outcome'.
CONTEXT is as in `latex-babel-run-named'.  Inline code has no
%#+RESULTS line, so it is never cached."
  (unless (latex-babel-inline-lang call)
    (user-error "Inline call has no language"))
  (latex-babel-evaluate (latex-babel-inline-to-block call) :context context))

(defun latex-babel--run-inline-call (call &optional context)
  "Run the block that the \\lbcall CALL names and return a `latex-babel-outcome'.
The call's optional header arguments and its arguments are added to
the block's own, as for a %#+CALL: line.  CONTEXT is as in
`latex-babel-run-named'."
  (let ((parts (or (latex-babel-parse-call-text (latex-babel-inline-call call))
                   (user-error "Cannot read the call %s" (latex-babel-inline-call call)))))
    (latex-babel-run-named
     (nth 0 parts)
     (latex-babel-call-extra-params
      (latex-babel-call--create
       :name (nth 0 parts)
       :inside (latex-babel-inline-header-string call)
       :args (nth 2 parts)
       :end-header (nth 3 parts)))
     context)))

;;;###autoload
(defun latex-babel-execute-inline (&optional call context)
  "Run the inline CALL at point and write its value in \\lbresult.
CALL is an \\lbinline code call or an \\lbcall of a named block.
Return the value.  CONTEXT is as in `latex-babel-run-named': when an
\\lbcall names a block that may not run there, do nothing."
  (interactive)
  (latex-babel-with-lookup-cache
   (let* ((call (or call (latex-babel-inline-at-point)
                    (user-error "No \\lbinline or \\lbcall at point")))
          (latex-babel--document-directory (latex-babel-document-directory))
          (outcome (if (latex-babel-inline-call call)
                       (latex-babel--run-inline-call call context)
                     (latex-babel--run-inline-code call context)))
          (value (and outcome (latex-babel-outcome-value outcome)))
          (params (and outcome (latex-babel-outcome-params outcome)))
          (rp (cdr (assq :result-params params))))
     (unless (or (null outcome) (member "silent" rp) (member "none" rp))
       (let ((text (concat "\\lbresult{" (latex-babel-inline-format value params) "}"))
             (beg (or (latex-babel-inline-result-begin call) (latex-babel-inline-end call)))
             (end (or (latex-babel-inline-result-end call) (latex-babel-inline-end call))))
         (save-excursion
           (delete-region beg end)
           (goto-char beg)
           (insert text))))
     value)))

;;;###autoload
(defun latex-babel-execute-inline-buffer (&optional beg end context)
  "Run every inline call in the buffer, from top to bottom.
Calls whose :eval value turns them off in CONTEXT, :eval (the
default) or :export, are skipped.  Return how many ran.  BEG and
END, buffer positions or markers, limit the calls to those that
start between them."
  (interactive)
  (latex-babel-with-lookup-cache
   (let ((count 0)
         (context (or context :eval)))
     (latex-babel-map-inline-calls
      (lambda (call)
        (when (and (latex-babel--in-range-p (latex-babel-inline-begin call) beg end)
                   (latex-babel-eval-allowed-p (latex-babel-inline-params-raw call) context))
          (latex-babel-execute-inline call context)
          (setq count (1+ count)))))
     (when (called-interactively-p 'interactive)
       (message "latex-babel: ran %d inline calls" count))
     count)))

;;; Sessions

(defun latex-babel--session-params (block)
  "Return the processed parameters of BLOCK, checking that it has a session."
  (let* ((params (latex-babel--prepare-params block nil))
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
         (default-directory (latex-babel--run-directory params))
         (init (intern (format "org-babel-%s-initiate-session" lang)))
         (shell-p (and (not (fboundp init))
                       (member lang latex-babel--shell-names)))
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
  (let* ((block (latex-babel--block-or-error nil))
         (lang (latex-babel-block-lang block))
         (_ (latex-babel--executor lang))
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
   (let* ((block (latex-babel--block-or-error nil))
          (lang (latex-babel-block-lang block))
          (_ (latex-babel--executor lang))
          (params (latex-babel--session-params block))
          (cmd (intern (concat "org-babel-load-session:" lang))))
     (unless (fboundp cmd)
       (user-error "The %s backend cannot load code into a session" lang))
     (latex-babel--check-eval block params)
     (let ((buf (funcall cmd (cdr (assq :session params))
                         (latex-babel-block-expanded-body block params :eval)
                         params)))
       (when (and buf (get-buffer buf))
         (display-buffer buf))))))

(defun latex-babel--in-range-p (pos beg end)
  "Return non-nil when POS lies in [BEG, END); a nil limit is open."
  (and (or (null beg) (>= pos beg))
       (or (null end) (< pos end))))

(defun latex-babel-block-runnable-p (block context)
  "Return non-nil when a buffer-wide run in CONTEXT should run BLOCK.
CONTEXT is :eval for the run commands and :export for weaving.  This
is the one rule that both use, like a single checklist at the door
of the lab:

- a block without a language, such as a plain Verbatim, has nothing
  to run;
- a block whose :eval value turns it off in CONTEXT is skipped, with
  the file-wide %#+PROPERTY lines merged in, so a document-wide
  :eval never counts;
- on export, a block with :results none is skipped, because the
  woven file would show nothing from it."
  (let ((params (latex-babel-block-raw-params block)))
    (and (latex-babel-block-lang block)
         (latex-babel-eval-allowed-p params context)
         (not (and (eq context :export)
                   (member "none" (split-string
                                   (format "%s" (or (cdr (assq :results params)) "")))))))))

(defun latex-babel-execute-range (beg end &optional context)
  "Run each block, CALL line and inline call from BEG up to END.
Each must begin at or after BEG and before END.  BEG and END may be
nil for the start and end of the buffer.  They should be markers
when they are not nil, so that results inserted above END move it.
CONTEXT is :eval (the default) for the run commands or :export for
weaving; `latex-babel-block-runnable-p' and the :eval value of each
call decide in that context what runs.  Blocks and CALL lines run
first, top to bottom, then inline calls.  Return how many ran."
  (let ((count 0)
        (context (or context :eval)))
    (latex-babel-map-executables-editing
     (lambda (block)
       (when (and (latex-babel--in-range-p (latex-babel-block-begin block) beg end)
                  (latex-babel-block-runnable-p block context))
         (latex-babel-execute-src-block block)
         (setq count (1+ count))))
     (lambda (call)
       (when (and (latex-babel--in-range-p (latex-babel-call-begin call) beg end)
                  (latex-babel-execute-call-line call context))
         (setq count (1+ count)))))
    (+ count (latex-babel-execute-inline-buffer beg end context))))

;;;###autoload
(defun latex-babel-execute-buffer ()
  "Run every source block and %#+CALL: line in the buffer, top to bottom.
Then run every inline \\lbinline and \\lbcall, also from top to
bottom.  Blocks, calls and inline calls with :eval never or no are
skipped, whether the value is set on them or in a %#+PROPERTY line."
  (interactive)
  (latex-babel-with-lookup-cache
   (message "latex-babel: ran %d blocks and inline calls"
            (latex-babel-execute-range nil nil))))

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

;;;###autoload
(defun latex-babel-execute-section ()
  "Run each block, CALL line and inline call in the section at point.
This is the LaTeX form of Org's `org-babel-execute-subtree': the
section reaches from its \\section (or \\chapter, \\subsection and
so on) to the next heading of the same or a higher level, so its
subsections run too.  Return how many ran."
  (interactive)
  (latex-babel-with-lookup-cache
   (let* ((bounds (latex-babel-section-bounds))
          (beg (copy-marker (car bounds)))
          (end (copy-marker (cdr bounds))))
     (unwind-protect
         (let ((count (latex-babel-execute-range beg end)))
           (message "latex-babel: ran %d blocks and calls in this section" count)
           count)
       (set-marker beg nil)
       (set-marker end nil)))))

;;;###autoload
(defun latex-babel-execute-project ()
  "Run every block and inline call in every file of the document.
Files run in reading order, starting from the main file, so results
that later chapters read with :var are fresh.  Files that were not
open are opened, saved and closed again; files that were already open
are left with their new results unsaved, for you to review."
  (interactive)
  (latex-babel-with-lookup-cache
   (let ((files (if (latex-babel-project-multi-file-p)
                    (latex-babel-project-files)
                  (list (or (latex-babel-current-file)
                            (user-error "The buffer has no file")))))
         (unsaved nil))
     ;; Files that were not open are saved and closed right away, so
     ;; every result must be in before that.
     (let ((latex-babel-active-master (and (cdr files) (car files)))
           (latex-babel--force-sync t))
       (dolist (file files)
         (let* ((open (find-buffer-visiting file))
                (buf (or open (latex-babel-find-file-plain file))))
           (with-current-buffer buf
             (latex-babel-execute-buffer)
             (cond
              ((not open) (save-buffer) (kill-buffer buf))
              ((buffer-modified-p) (push (buffer-name) unsaved)))))))
     (message "latex-babel: ran %d file%s%s" (length files)
              (if (= (length files) 1) "" "s")
              (if unsaved
                  (concat "; unsaved: " (string-join (nreverse unsaved) ", "))
                ""))
     (length files))))

;;;###autoload
(defun latex-babel-remove-result (&optional block)
  "Delete the results of the source BLOCK, or of the block or CALL line at point."
  (interactive)
  (let* ((block (or block (latex-babel-block-at-point)
                    (let ((call (latex-babel-call-at-point)))
                      (and call (latex-babel-call-to-block call)))
                    (user-error "No source block at point")))
         (region (latex-babel-result-region block)))
    (when region
      (delete-region (latex-babel-block-end block) (cdr region)))))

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

(provide 'latex-babel-exec)
;;; latex-babel-exec.el ends here
