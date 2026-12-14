;;; latex-babel-cache.el --- Cache block results with a hash -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Blaine Mooers

;; Author: Blaine Mooers <blaine-mooers@ou.edu>
;; URL: https://github.com/MooersLab/latex-babel-el

;; This file is not part of GNU Emacs.
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; With :cache yes, a block's results line carries a fingerprint of the
;; code and its inputs:
;;
;;   %#+RESULTS[4f1c...]: fit
;;
;; Before the block runs again, latex-babel computes a new fingerprint.
;; When it matches the stored one, the old results are still correct,
;; so the block does not run and the stored results are used instead.
;; The fingerprint is Org's own `org-babel-sha1-hash', so it covers the
;; language, the body, the values of :var inputs and the header
;; arguments that change the result.

;;; Code:

(require 'ob-core)
(require 'latex-babel-parse)
(require 'latex-babel-ref)

(defun latex-babel-cache-p (params)
  "Return non-nil when PARAMS ask for caching with :cache yes."
  (equal (cdr (assq :cache params)) "yes"))

(defun latex-babel-block-hash (block params &optional body)
  "Return the SHA-1 fingerprint of BLOCK with processed PARAMS.
BODY, when given, replaces the block's own body, for example after
noweb expansion."
  (let ((info (list (latex-babel-block-lang block)
                    (or body (latex-babel-block-body block))
                    ;; Noweb is expanded by latex-babel before hashing,
                    ;; so Org must not try to expand it again.
                    (cons '(:noweb . "no") (copy-alist params))
                    ""
                    (latex-babel-block-name block)
                    (latex-babel-block-begin block)
                    nil)))
    (org-babel-sha1-hash info :eval)))

(defun latex-babel-stored-hash (block)
  "Return the hash stored in the %#+RESULTS line of BLOCK, or nil."
  (let ((region (latex-babel-result-region block)))
    (when region
      (save-excursion
        (save-match-data
          (goto-char (car region))
          (let ((case-fold-search t))
            (when (looking-at latex-babel--results-line-regexp)
              (match-string-no-properties 1))))))))

(defun latex-babel-stored-result (block)
  "Read the results of BLOCK back from the buffer and return the value."
  (let ((region (latex-babel-result-region block)))
    (when region
      (save-excursion
        (goto-char (car region))
        (forward-line 1)
        (latex-babel-read-results-at-point)))))

(defun latex-babel-cache-hit (block params hash)
  "Return (t . VALUE) when BLOCK has stored results matching HASH.
PARAMS must ask for caching.  Return nil on a cache miss."
  (when (and hash (latex-babel-cache-p params)
             (equal hash (latex-babel-stored-hash block)))
    (cons t (latex-babel-stored-result block))))

;;;###autoload
(defun latex-babel-clear-cache ()
  "Remove every stored hash from the %#+RESULTS lines in the buffer.
The next run of each cached block then runs the code again."
  (interactive)
  (save-excursion
    (goto-char (point-min))
    (let ((case-fold-search t)
          (count 0))
      (while (re-search-forward "^\\([ \t]*%#\\+RESULTS\\)\\[[^]\n]*\\]:" nil t)
        (replace-match "\\1:")
        (setq count (1+ count)))
      (message "latex-babel: cleared %d cached results" count))))

(provide 'latex-babel-cache)
;;; latex-babel-cache.el ends here
