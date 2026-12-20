;;; latex-babel-helpers-test.el --- ERT tests for small helper functions -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Tests for the helper functions that the readability refactor of
;; 2026-12-20 pulled out of longer functions: reading header lines,
;; formatting results by kind, planning and applying weave edits,
;; the outcome of an :async child, and naming edit buffers.  Each
;; helper is tested on its own, so a later change that breaks one
;; shows up here, close to its cause, and not only in the end-to-end
;; tests.

;;; Code:

(require 'ert)
(require 'latex-babel-test)

;;; Parsing

(ert-deftest latex-babel-test-read-header-lines ()
  "The header reader returns the top line, the name and the headers."
  (latex-babel-test-with-buffer
      (concat "Text.\n"
              "%#+name: sq\n"
              "%#+header: :var x=2\n"
              "%#+header: :results output\n"
              "\\begin{minted}{python}\nprint(1)\n\\end{minted}\n")
    (goto-char (point-min))
    (search-forward "\\begin")
    (let ((begin (line-beginning-position)))
      (pcase-let ((`(,header-begin ,name ,headers)
                   (latex-babel--read-header-lines begin)))
        (should (= header-begin (save-excursion
                                  (goto-char (point-min))
                                  (forward-line 1)
                                  (point))))
        (should (equal name "sq"))
        (should (equal headers '(":var x=2" ":results output")))
        ;; Point does not move.
        (should (= (point) (+ begin (length "\\begin"))))))))

(ert-deftest latex-babel-test-read-header-lines-none ()
  "A block with no header lines starts its header at its \\begin line."
  (latex-babel-test-with-buffer
      "Text.\n\\begin{minted}{python}\nprint(1)\n\\end{minted}\n"
    (search-forward "\\begin")
    (let ((begin (line-beginning-position)))
      (should (equal (latex-babel--read-header-lines begin)
                     (list begin nil nil))))))

;;; Results

(ert-deftest latex-babel-test-format-by-kind ()
  "Each result kind goes to its own formatter."
  (should (equal (latex-babel--format-by-kind 'verbatim "hi" nil)
                 (latex-babel-format-verbatim "hi")))
  (should (equal (latex-babel--format-by-kind 'list '("a" "b") nil)
                 (latex-babel-format-list '("a" "b"))))
  (should (equal (latex-babel--format-by-kind 'raw "\\textbf{x}" nil)
                 (latex-babel-format-raw "\\textbf{x}")))
  ;; A single value asked for as a table becomes a table of one cell.
  (should (equal (latex-babel--format-by-kind 'table 5 nil)
                 (latex-babel-table-to-tabular '((5)) nil)))
  (should (equal (latex-babel--format-by-kind 'row '(1 2) nil)
                 (latex-babel-table-to-tabular '((1 2)) nil))))

;;; Weaving

(ert-deftest latex-babel-test-weave-exports-default ()
  "A block without :exports exports its code."
  (should (equal (latex-babel--weave-exports nil) "code"))
  (should (equal (latex-babel--weave-exports '((:exports . "both"))) "both"))
  (should-error (latex-babel--weave-exports '((:exports . "all")))
                :type 'user-error))

(ert-deftest latex-babel-test-weave-block-plan ()
  "The plan for :exports none removes the whole block and changes nothing."
  (latex-babel-test-with-buffer
      (concat "A.\n%#+header: :exports none\n"
              "\\begin{minted}{elisp}\n(+ 1 2)\n\\end{minted}\nB.\n")
    (let* ((before (buffer-string))
           (block (progn (search-forward "(+ 1")
                         (latex-babel-block-at-point)))
           (plan (latex-babel--weave-block-plan block)))
      (should (equal (buffer-string) before))
      (should (null (cdr plan)))
      (should (= (length (car plan)) 1))
      (latex-babel--apply-edits (car plan))
      (should (equal (buffer-string) "A.\nB.\n")))))

(ert-deftest latex-babel-test-weave-block-plan-warning ()
  "The plan warns about a block that should show results but has none."
  (latex-babel-test-with-buffer
      (concat "%#+name: sum\n%#+header: :exports results\n"
              "\\begin{minted}{elisp}\n(+ 1 2)\n\\end{minted}\n")
    (search-forward "(+ 1")
    (let ((plan (latex-babel--weave-block-plan (latex-babel-block-at-point))))
      (should (equal (cdr plan)
                     "line 3: emacs-lisp block sum has :exports results but no results")))))

(ert-deftest latex-babel-test-apply-edits-bottom-up ()
  "Edits apply from the bottom up, so earlier positions stay right."
  (with-temp-buffer
    (insert "0123456789")
    (latex-babel--apply-edits (list (cons (cons 2 4) "AB")
                                    (cons (cons 6 8) "")))
    (should (equal (buffer-string) "0AB34789"))))

(ert-deftest latex-babel-test-strip-header-comments ()
  "Every %#+ line goes, other comments stay."
  (with-temp-buffer
    (insert "a\n%#+name: x\n  %#+header: :var y=1\n% plain\nb\n")
    (latex-babel--strip-header-comments)
    (should (equal (buffer-string) "a\n% plain\nb\n"))))

;;; Asynchronous runs

(ert-deftest latex-babel-test-async-shows-placeholder ()
  "Only runs that replace their results show a placeholder."
  (should (latex-babel--async-shows-placeholder-p '("replace" "output")))
  (dolist (kept '("append" "prepend" "silent" "none"))
    (should-not (latex-babel--async-shows-placeholder-p (list kept "output")))))

(ert-deftest latex-babel-test-async-error-tail ()
  "The error tail is the trimmed end of the error buffer."
  (let ((buf (generate-new-buffer " *lb-err*")))
    (unwind-protect
        (progn
          (with-current-buffer buf
            (insert (make-string 400 ?x) "\n  boom  \n"))
          (let ((tail (latex-babel--async-error-tail buf)))
            (should (string-suffix-p "boom" tail))
            (should (<= (length tail) 300))))
      (kill-buffer buf)))
  (should (equal (latex-babel--async-error-tail nil) "")))

(ert-deftest latex-babel-test-async-cleanup ()
  "Cleanup deletes the script and kills both buffers."
  (let ((script (make-temp-file "lb-script"))
        (out (generate-new-buffer " *lb-out*"))
        (err (generate-new-buffer " *lb-err*")))
    (latex-babel--async-cleanup script out err)
    (should-not (file-exists-p script))
    (should-not (buffer-live-p out))
    (should-not (buffer-live-p err))))

(ert-deftest latex-babel-test-block-at-marker ()
  "A marker finds its block, and a moved block is not found."
  (latex-babel-test-with-buffer
      "Text.\n\\begin{minted}{elisp}\n(+ 1 2)\n\\end{minted}\n"
    (search-forward "\\begin")
    (let ((marker (copy-marker (line-beginning-position))))
      (should (latex-babel--block-at-marker marker))
      ;; Text typed at the start of the \begin line keeps the marker
      ;; there, but the block now starts elsewhere on the line.
      (goto-char marker)
      (insert "x")
      (set-marker marker (point-min))
      (should-not (latex-babel--block-at-marker marker))
      (set-marker marker nil))))

;;; Edit buffers

(ert-deftest latex-babel-test-edit-buffer-name ()
  "The edit buffer is named after the block's language and name."
  (latex-babel-test-with-buffer
      "%#+name: sq\n\\begin{minted}{python}\nprint(1)\n\\end{minted}\n"
    (search-forward "print")
    (should (equal (latex-babel-edit--buffer-name (latex-babel-block-at-point))
                   "*latex-babel edit python sq*"))))

(provide 'latex-babel-helpers-test)
;;; latex-babel-helpers-test.el ends here
