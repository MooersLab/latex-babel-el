;;; latex-babel-inline.el --- Inline code in LaTeX prose -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Blaine Mooers

;; Author: Blaine Mooers <blaine-mooers@ou.edu>
;; URL: https://github.com/MooersLab/latex-babel-el

;; This file is not part of GNU Emacs.
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Inline code puts a computed value in the middle of a sentence, like
;; Org's src_python{...}.  Write
;;
;;   The mean is \lbinline{python}{return round(sum(xs)/len(xs), 2)}.
;;
;; and press C-c C-c on it.  latex-babel runs the code and writes the
;; value right after the call:
;;
;;   The mean is \lbinline{python}{return ...}\lbresult{3.14}.
;;
;; latex-babel.sty makes \lbinline print nothing and \lbresult print
;; its argument, so the reader sees "The mean is 3.14."  Header
;; arguments go in an optional first argument:
;;
;;   \lbinline[:session py :results raw]{python}{...}
;;
;; Values are escaped for LaTeX unless :results raw or latex is given.
;; LaTeX reads the code as a macro argument, so a % in the code starts
;; a comment; avoid % in inline code.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'latex-babel-parse)
(require 'latex-babel-noweb)

(declare-function latex-babel-process-params "latex-babel-exec" (block &optional extra-params))
(declare-function latex-babel--run "latex-babel-exec" (block params))
(declare-function latex-babel--check-eval "latex-babel-exec" (block params))
(declare-function latex-babel-value-to-string "latex-babel-results" (value))
(declare-function latex-babel-escape "latex-babel-results" (text))

(defcustom latex-babel-inline-default-header-args ":exports results"
  "Header arguments that every inline call starts with.
The call's own optional argument overrides them."
  :type 'string
  :group 'latex-babel)

(defvar latex-babel-inline--syntax-table
  (let ((table (make-syntax-table)))
    (modify-syntax-entry ?\{ "(}" table)
    (modify-syntax-entry ?\} "){" table)
    (modify-syntax-entry ?\[ "(]" table)
    (modify-syntax-entry ?\] ")[" table)
    (modify-syntax-entry ?\( "." table)
    (modify-syntax-entry ?\) "." table)
    (modify-syntax-entry ?\\ "\\" table)
    (modify-syntax-entry ?\" "." table)
    (modify-syntax-entry ?% "." table)
    table)
  "Syntax table that matches LaTeX braces and brackets.")

(cl-defstruct (latex-babel-inline (:constructor latex-babel-inline--create)
                                  (:copier nil))
  "An inline call found in the buffer."
  begin end lang code header-string result-begin result-end)

(defun latex-babel--group-at (pos open)
  "Return (BEG . END) of the balanced group opened by OPEN at POS.
BEG and END are just inside the delimiters.  Return nil when there is
no such group."
  (when (eq (char-after pos) open)
    (with-syntax-table latex-babel-inline--syntax-table
      (save-excursion
        (goto-char pos)
        (condition-case nil
            (progn (forward-sexp 1)
                   (cons (1+ pos) (1- (point))))
          (scan-error nil))))))

(defun latex-babel--parse-inline-at (start)
  "Parse the \\lbinline call beginning at START.
Return a `latex-babel-inline', or nil when the call is malformed."
  (save-excursion
    (goto-char (+ start (length "\\lbinline")))
    (let (opts lang code)
      (skip-chars-forward " \t")
      (when (eq (char-after) ?\[)
        (let ((g (latex-babel--group-at (point) ?\[)))
          (when g
            (setq opts (buffer-substring-no-properties (car g) (cdr g)))
            (goto-char (1+ (cdr g))))))
      (skip-chars-forward " \t")
      (let ((g (latex-babel--group-at (point) ?\{)))
        (when g
          (setq lang (buffer-substring-no-properties (car g) (cdr g)))
          (goto-char (1+ (cdr g)))
          (skip-chars-forward " \t")
          (let ((g2 (latex-babel--group-at (point) ?\{)))
            (when g2
              (setq code (buffer-substring-no-properties (car g2) (cdr g2)))
              (goto-char (1+ (cdr g2)))
              (let ((end (point))
                    rbeg rend)
                (when (looking-at "[ \t]*\\\\lbresult{")
                  (let* ((brace (1- (match-end 0)))
                         (g3 (latex-babel--group-at brace ?\{)))
                    (when g3
                      (setq rbeg (match-beginning 0)
                            rend (1+ (cdr g3))))))
                (latex-babel-inline--create
                 :begin start :end end
                 :lang (latex-babel-normalize-language lang)
                 :code code
                 :header-string (string-join
                                 (delq nil (list latex-babel-inline-default-header-args opts))
                                 " ")
                 :result-begin rbeg :result-end rend)))))))))

(defun latex-babel-inline-at-point ()
  "Return the inline call at point, including its \\lbresult, or nil."
  (save-excursion
    (let ((pos (point))
          (case-fold-search nil)
          found)
      (end-of-line)
      (let ((limit (save-excursion (forward-line -3) (point))))
        (while (and (not found) (search-backward "\\lbinline" limit t))
          (let ((call (latex-babel--parse-inline-at (point))))
            (when (and call
                       (<= (latex-babel-inline-begin call) pos)
                       (<= pos (or (latex-babel-inline-result-end call)
                                   (latex-babel-inline-end call))))
              (setq found call)))))
      found)))

(defun latex-babel--inline-block (call)
  "Return a `latex-babel-block' that stands for the inline CALL."
  (latex-babel-block--create
   :lang (latex-babel-inline-lang call)
   :body (latex-babel-inline-code call)
   :header-string (latex-babel-inline-header-string call)
   :name nil :env "lbinline"
   :header-begin (latex-babel-inline-begin call)
   :begin (latex-babel-inline-begin call)
   :end (latex-babel-inline-end call)
   :body-begin (latex-babel-inline-begin call)
   :body-end (latex-babel-inline-end call)))

(defun latex-babel-inline-format (value params)
  "Return VALUE as text for an \\lbresult, using PARAMS."
  (let* ((rp (cdr (assq :result-params params)))
         (text (string-trim (latex-babel-value-to-string value)))
         (text (replace-regexp-in-string "\n+" " " text)))
    (if (or (member "raw" rp) (member "latex" rp))
        text
      (latex-babel-escape text))))

;;;###autoload
(defun latex-babel-execute-inline (&optional call)
  "Run the inline CALL at point and write its value in \\lbresult.
Return the value."
  (interactive)
  (let* ((call (or call (latex-babel-inline-at-point)
                   (user-error "No \\lbinline call at point")))
         (block (latex-babel--inline-block call))
         (lang (or (latex-babel-inline-lang call)
                   (user-error "Inline call has no language")))
         (params (latex-babel-process-params block))
         (_ (ignore lang))
         (_ (latex-babel--check-eval block params))
         (value (latex-babel--run block params))
         (rp (cdr (assq :result-params params))))
    (unless (or (member "silent" rp) (member "none" rp))
      (let ((text (concat "\\lbresult{" (latex-babel-inline-format value params) "}"))
            (beg (or (latex-babel-inline-result-begin call) (latex-babel-inline-end call)))
            (end (or (latex-babel-inline-result-end call) (latex-babel-inline-end call))))
        (save-excursion
          (delete-region beg end)
          (goto-char beg)
          (insert text))))
    value))

(defun latex-babel-map-inline-calls (fn)
  "Call FN with each inline call in the buffer, from top to bottom.
Calls run in reading order, so a call in a :session can use what an
earlier call set up.  A marker is placed at every call first, and
each call is parsed again just before FN sees it, so the results
that FN inserts do not leave later positions stale."
  (let (markers)
    (save-excursion
      (goto-char (point-min))
      (let ((case-fold-search nil))
        (while (search-forward "\\lbinline" nil t)
          (push (copy-marker (match-beginning 0)) markers))))
    (setq markers (nreverse markers))
    (unwind-protect
        (dolist (m markers)
          (save-excursion
            (let ((call (latex-babel--parse-inline-at m)))
              (when call (funcall fn call)))))
      (dolist (m markers) (set-marker m nil)))))

(defun latex-babel-inline-params-raw (call)
  "Return the unprocessed header arguments of the inline CALL.
They include the file-wide %#+PROPERTY lines."
  (latex-babel--block-params-raw (latex-babel--inline-block call)))

;;;###autoload
(defun latex-babel-execute-inline-buffer ()
  "Run every inline call in the buffer, from top to bottom.
Calls with :eval never or no are skipped.  Return how many ran."
  (interactive)
  (let ((count 0))
    (latex-babel-map-inline-calls
     (lambda (call)
       (when (latex-babel-eval-allowed-p (latex-babel-inline-params-raw call) :eval)
         (latex-babel-execute-inline call)
         (setq count (1+ count)))))
    (when (called-interactively-p 'interactive)
      (message "latex-babel: ran %d inline calls" count))
    count))

(provide 'latex-babel-inline)
;;; latex-babel-inline.el ends here
