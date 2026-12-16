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
;;
;; \lbcall[headers]{name(args)} runs a named block instead, like Org's
;; call_name(args), and writes its value in \lbresult in the same way.
;;
;; This file finds and formats inline calls.  The commands that run
;; them, `latex-babel-execute-inline' and
;; `latex-babel-execute-inline-buffer', live in latex-babel-exec.el.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'latex-babel-parse)
(require 'latex-babel-results)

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
  "An inline call found in the buffer.
An \\lbinline call has LANG and CODE.  An \\lbcall has CALL, the
text name(args) of the named block it runs, and no LANG or CODE."
  begin end lang code header-string result-begin result-end call)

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

(defconst latex-babel-inline-regexp "\\\\lb\\(inline\\|call\\)\\_>"
  "Regexp for the start of an inline call: \\lbinline or \\lbcall.
Group 1 is inline or call.")

(defun latex-babel--result-after (pos)
  "Return (BEG . END) of an \\lbresult{...} right after POS, or nil."
  (save-excursion
    (goto-char pos)
    (when (looking-at "[ \t]*\\\\lbresult{")
      (let* ((beg (match-beginning 0))
             (g (latex-babel--group-at (1- (match-end 0)) ?\{)))
        (when g (cons beg (1+ (cdr g))))))))

(defun latex-babel--parse-inline-at (start)
  "Parse the \\lbinline or \\lbcall call beginning at START.
Return a `latex-babel-inline', or nil when the call is malformed."
  (save-excursion
    (goto-char start)
    (if (looking-at "\\\\lbcall\\_>")
        (latex-babel--parse-lbcall-at start)
      (latex-babel--parse-lbinline-at start))))

(defun latex-babel--parse-lbcall-at (start)
  "Parse the \\lbcall[opts]{name(args)} call beginning at START.
Return a `latex-babel-inline', or nil when the call is malformed."
  (save-excursion
    (goto-char (+ start (length "\\lbcall")))
    (let (opts)
      (skip-chars-forward " \t")
      (when (eq (char-after) ?\[)
        (let ((g (latex-babel--group-at (point) ?\[)))
          (when g
            (setq opts (buffer-substring-no-properties (car g) (cdr g)))
            (goto-char (1+ (cdr g))))))
      (skip-chars-forward " \t")
      (let ((g (latex-babel--group-at (point) ?\{)))
        (when g
          (let* ((end (1+ (cdr g)))
                 (result (latex-babel--result-after end)))
            (latex-babel-inline--create
             :begin start :end end
             :call (string-trim (buffer-substring-no-properties (car g) (cdr g)))
             :header-string (string-join
                             (delq nil (list latex-babel-inline-default-header-args opts))
                             " ")
             :result-begin (car result) :result-end (cdr result))))))))

(defun latex-babel--parse-lbinline-at (start)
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
              (let* ((end (point))
                     (result (latex-babel--result-after end))
                     (rbeg (car result))
                     (rend (cdr result)))
                (latex-babel-inline--create
                 :begin start :end end
                 :lang (latex-babel-normalize-language lang)
                 :code code
                 :header-string (string-join
                                 (delq nil (list latex-babel-inline-default-header-args opts))
                                 " ")
                 :result-begin rbeg :result-end rend)))))))))

(defun latex-babel-inline-at-point ()
  "Return the \\lbinline or \\lbcall at point, with its \\lbresult, or nil."
  (save-excursion
    (let ((pos (point))
          (case-fold-search nil)
          found)
      (end-of-line)
      (let ((limit (save-excursion (forward-line -3) (point))))
        (while (and (not found) (re-search-backward latex-babel-inline-regexp limit t))
          (let ((call (latex-babel--parse-inline-at (point))))
            (when (and call
                       (<= (latex-babel-inline-begin call) pos)
                       (<= pos (or (latex-babel-inline-result-end call)
                                   (latex-babel-inline-end call))))
              (setq found call)))))
      found)))

(defun latex-babel-inline-to-block (call)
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

(defun latex-babel-map-inline-calls (fn)
  "Call FN with each \\lbinline and \\lbcall in the buffer, from top to bottom.
Calls run in reading order, so a call in a :session can use what an
earlier call set up.  A marker is placed at every call first, and
each call is parsed again just before FN sees it, so the results
that FN inserts do not leave later positions stale."
  (let (markers)
    (save-excursion
      (goto-char (point-min))
      (let ((case-fold-search nil))
        (while (re-search-forward latex-babel-inline-regexp nil t)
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
  (latex-babel-block-raw-params (latex-babel-inline-to-block call)))

(provide 'latex-babel-inline)
;;; latex-babel-inline.el ends here
