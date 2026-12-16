;;; latex-babel-lob.el --- Library of Babel for LaTeX documents -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Blaine Mooers

;; Author: Blaine Mooers <blaine-mooers@ou.edu>
;; URL: https://github.com/MooersLab/latex-babel-el

;; This file is not part of GNU Emacs.
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; The Library of Babel is a shelf of named blocks that every document
;; can borrow from, like a lab's shared protocol binder.  Org keeps the
;; shelf in `org-babel-library-of-babel' and fills it with
;; `org-babel-lob-ingest'.  latex-babel reads the same shelf, so one
;; library serves Org files and LaTeX documents alike.
;;
;;   (latex-babel-lob-ingest "~/lib/library.org")   ; Org blocks
;;   (latex-babel-lob-ingest "~/lib/library.tex")   ; LaTeX blocks
;;
;; A name that is not found in the document, or in the other files of
;; a document split over several files, is then looked up in the
;; library.  That works for :var references, :post, %#+CALL: lines and
;; \lbcall.  A library block runs in the document that asked for it, so
;; its :file results and :dir start from that document's folder.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'ob-core)
(require 'ob-lob)
(require 'latex-babel-parse)
(require 'latex-babel-project)
(require 'latex-babel-noweb)

(defun latex-babel-lob-block (name)
  "Return the Library of Babel block called NAME as a `latex-babel-block'.
Return nil when the library has no such block.  The block has no
buffer positions; its header arguments are in its params slot."
  (let ((info (cdr (assoc-string name org-babel-library-of-babel))))
    (when info
      (latex-babel-block--create
       :lang (latex-babel-normalize-language (nth 0 info))
       :body (nth 1 info)
       :header-string ""
       :params (cl-remove-if (lambda (p)
                               (memq (car p) '(:result-params :result-type)))
                             (nth 2 info))
       :name name
       :env "library"))))

(defun latex-babel--lob-ingest-tex ()
  "Add every named block of the current LaTeX buffer to the library.
Return how many were added."
  (let ((count 0))
    (latex-babel-map-src-blocks
     (lambda (block)
       (let ((name (latex-babel-block-name block))
             (lang (latex-babel-block-lang block)))
         (when (and name lang)
           (let* ((params (latex-babel-block-raw-params block))
                  ;; Expand noweb references now, as Org does, because
                  ;; the blocks they name stay behind in this file.
                  (body (latex-babel-block-expanded-body block params :eval))
                  (sym (intern name)))
             (setq org-babel-library-of-babel
                   (cons (cons sym (list lang body params "" name nil nil))
                         (assq-delete-all sym org-babel-library-of-babel)))
             (setq count (1+ count)))))))
    count))

;;;###autoload
(defun latex-babel-lob-ingest (&optional file)
  "Add the named source blocks of FILE to the Library of Babel.
FILE may be an Org file, read by `org-babel-lob-ingest', or a LaTeX
file, whose %#+name: blocks are added.  Without FILE, add the named
blocks of the current buffer.  Return how many blocks were added."
  (interactive (list (read-file-name "Add to the Library of Babel: " nil nil t)))
  (let ((count
         (cond
          ((null file) (latex-babel--lob-ingest-tex))
          ((string-match-p "\\.org\\'" file)
           (org-babel-lob-ingest (expand-file-name file)))
          ;; A buffer that visits FILE is used as it is; otherwise
          ;; FILE is read into a temporary buffer, so no buffer is left
          ;; behind.
          (t (latex-babel-with-file-buffer (expand-file-name file)
               (latex-babel--lob-ingest-tex))))))
    (message "latex-babel: %d block%s added to the Library of Babel"
             count (if (= count 1) "" "s"))
    count))

(provide 'latex-babel-lob)
;;; latex-babel-lob.el ends here
