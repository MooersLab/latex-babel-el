;;; latex-babel-edit-inline-test.el --- ERT tests for C-c ' and inline code -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Phase 6 tests: the edit buffer, inline \lbinline calls, and the
;; optional polymode support.  The polymode test is skipped when
;; polymode is not on the load path.

;;; Code:

(require 'ert)
(require 'latex-babel-test)

(defvar latex-babel-polymode-host-mode)

(defmacro latex-babel-test-with-edit (text &rest body)
  "Run BODY in a document holding TEXT, with the edit buffer open.
Inside BODY, `doc' is the document and `edit' is the edit buffer.
The edit buffer is killed afterward even when BODY fails."
  (declare (indent 1) (debug t))
  `(latex-babel-test-with-buffer ,text
     (let* ((doc (current-buffer))
            (latex-babel-edit-window-setup 'current-window)
            (edit (save-window-excursion (latex-babel-edit-src-block))))
       (ignore doc)
       (unwind-protect
           (progn ,@body)
         (when (buffer-live-p edit)
           (with-current-buffer edit (set-buffer-modified-p nil))
           (kill-buffer edit))))))

(defun latex-babel-test--edit-replace (edit text)
  "Replace the contents of the edit buffer EDIT with TEXT."
  (with-current-buffer edit
    (erase-buffer)
    (insert text)))

;;; The edit buffer

(ert-deftest latex-babel-test-edit-roundtrip ()
  "Code edited in the edit buffer goes back with its indentation."
  (latex-babel-test-with-edit
      "Before.\n\\begin{lbsrc}{elisp}\n  (+ 1-!- 2)\n\\end{lbsrc}\nAfter.\n"
    (with-current-buffer edit
      (should latex-babel-edit-mode)
      (should (derived-mode-p 'emacs-lisp-mode))
      (should (equal (buffer-string) "(+ 1 2)")))
    (latex-babel-test--edit-replace edit "(+ 1 2)\n(* 3 4)")
    (save-window-excursion
      (with-current-buffer edit (latex-babel-edit-exit)))
    (should-not (buffer-live-p edit))
    (with-current-buffer doc
      (should (equal (buffer-string)
                     "Before.\n\\begin{lbsrc}{elisp}\n  (+ 1 2)\n  (* 3 4)\n\\end{lbsrc}\nAfter.\n")))))

(ert-deftest latex-babel-test-edit-abort ()
  "C-c C-k closes the edit buffer and leaves the document alone."
  (latex-babel-test-with-edit
      "\\begin{lbsrc}{elisp}\n(+ 1-!- 2)\n\\end{lbsrc}\n"
    (latex-babel-test--edit-replace edit "(error \"changed\")")
    (save-window-excursion
      (with-current-buffer edit (latex-babel-edit-abort)))
    (should-not (buffer-live-p edit))
    (with-current-buffer doc
      (should (equal (buffer-string)
                     "\\begin{lbsrc}{elisp}\n(+ 1 2)\n\\end{lbsrc}\n")))))

(ert-deftest latex-babel-test-edit-reuses-buffer ()
  "A second C-c ' on the same block returns the same edit buffer."
  (latex-babel-test-with-edit
      "\\begin{lbsrc}{elisp}\n(+ 1-!- 2)\n\\end{lbsrc}\n"
    (with-current-buffer doc
      (should (eq edit (save-window-excursion (latex-babel-edit-src-block)))))))

(ert-deftest latex-babel-test-edit-survives-document-edits ()
  "Text added above the block while editing does not misplace the code."
  (latex-babel-test-with-edit
      "Intro.\n\\begin{lbsrc}{elisp}\n(+ 1-!- 2)\n\\end{lbsrc}\nEnd.\n"
    (with-current-buffer doc
      (goto-char (point-min))
      (insert "A new first line.\n"))
    (latex-babel-test--edit-replace edit "(- 5 1)")
    (save-window-excursion
      (with-current-buffer edit (latex-babel-edit-exit)))
    (with-current-buffer doc
      (should (equal (buffer-string)
                     "A new first line.\nIntro.\n\\begin{lbsrc}{elisp}\n(- 5 1)\n\\end{lbsrc}\nEnd.\n")))))

(ert-deftest latex-babel-test-edit-empty-body ()
  "An empty block can be filled through the edit buffer."
  (latex-babel-test-with-buffer
      "\\begin{lbsrc}{elisp}-!-\n\\end{lbsrc}\n"
    (let* ((doc (current-buffer))
           (latex-babel-edit-window-setup 'current-window)
           (edit (save-window-excursion (latex-babel-edit-src-block))))
      (unwind-protect
          (progn
            (latex-babel-test--edit-replace edit "(+ 2 2)")
            (save-window-excursion
              (with-current-buffer edit (latex-babel-edit-exit)))
            (with-current-buffer doc
              (should (equal (buffer-string)
                             "\\begin{lbsrc}{elisp}\n(+ 2 2)\n\\end{lbsrc}\n"))))
        (when (buffer-live-p edit) (kill-buffer edit))))))

(ert-deftest latex-babel-test-edit-special-outside-block ()
  "C-c ' outside a block does not open an edit buffer."
  (latex-babel-test-with-buffer "Just prose-!- here.\n"
    (should-error (latex-babel-edit-special) :type 'user-error)))

;;; Inline code

(ert-deftest latex-babel-test-inline-parse ()
  "An inline call is read with its options, language and code."
  (latex-babel-test-with-buffer
      "The sum is \\lbinline[:results raw]{elisp}{(+ 1 {2})}-!-\\lbresult{old}.\n"
    (let ((call (latex-babel-inline-at-point)))
      (should call)
      (should (equal (latex-babel-inline-lang call) "emacs-lisp"))
      (should (equal (latex-babel-inline-code call) "(+ 1 {2})"))
      (should (equal (latex-babel-inline-header-string call)
                     ":exports results :results raw"))
      (should (equal (buffer-substring (latex-babel-inline-result-begin call)
                                       (latex-babel-inline-result-end call))
                     "\\lbresult{old}")))))

(ert-deftest latex-babel-test-inline-execute ()
  "Running an inline call adds \\lbresult, and running it again replaces it."
  (latex-babel-test-with-buffer
      "Answer: \\lbinline{elisp}{(* 6-!- 7)}.\n"
    (should (equal (latex-babel-execute-inline) 42))
    (should (equal (buffer-string)
                   "Answer: \\lbinline{elisp}{(* 6 7)}\\lbresult{42}.\n"))
    (latex-babel-execute-inline)
    (should (equal (buffer-string)
                   "Answer: \\lbinline{elisp}{(* 6 7)}\\lbresult{42}.\n"))))

(ert-deftest latex-babel-test-inline-escape-and-raw ()
  "Values are escaped for LaTeX unless :results raw is given."
  (latex-babel-test-with-buffer
      "A \\lbinline{elisp}{\"50% & more\"}-!- B\n"
    (latex-babel-execute-inline)
    (should (string-match-p (regexp-quote "\\lbresult{50\\% \\& more}")
                            (buffer-string))))
  (latex-babel-test-with-buffer
      "A \\lbinline[:results raw]{elisp}{\"$x^2$\"}-!- B\n"
    (latex-babel-execute-inline)
    (should (string-match-p (regexp-quote "\\lbresult{$x^2$}")
                            (buffer-string)))))

(ert-deftest latex-babel-test-inline-ctrl-c-ctrl-c ()
  "C-c C-c on an inline call runs it, also with point on its result."
  (latex-babel-test-with-buffer
      "X \\lbinline{elisp}{(+ 1 1)}\\lbresult{ol-!-d} Y\n"
    (latex-babel-ctrl-c-ctrl-c)
    (should (equal (buffer-string)
                   "X \\lbinline{elisp}{(+ 1 1)}\\lbresult{2} Y\n"))))

(ert-deftest latex-babel-test-inline-in-execute-buffer ()
  "Running the whole buffer runs the blocks and the inline calls."
  (latex-babel-test-with-buffer
      (concat "One \\lbinline{elisp}{(+ 1 0)} and two \\lbinline{elisp}{(+ 1 1)}.\n"
              "\\begin{lbsrc}{elisp}\n(+ 2 1)\n\\end{lbsrc}\n")
    (latex-babel-execute-buffer)
    (let ((s (buffer-string)))
      (should (string-match-p (regexp-quote "(+ 1 0)}\\lbresult{1}") s))
      (should (string-match-p (regexp-quote "(+ 1 1)}\\lbresult{2}") s))
      (should (string-match-p "%#\\+RESULTS:" s)))))

(ert-deftest latex-babel-test-inline-silent ()
  "An inline call with :results silent leaves the text alone."
  (latex-babel-test-with-buffer
      "Z \\lbinline[:results silent]{elisp}{(+ 3 3)}-!-\n"
    (should (equal (latex-babel-execute-inline) 6))
    (should-not (string-match-p "lbresult" (buffer-string)))))

(ert-deftest latex-babel-test-inline-python ()
  "Inline Python gives its value through return."
  (skip-unless (latex-babel-test--python-p))
  (require 'ob-python)
  (latex-babel-test-with-buffer
      "Mean \\lbinline{python}{return sum([1, 2, 3]) / 3}-!-.\n"
    (latex-babel-execute-inline)
    (should (string-match-p (regexp-quote "\\lbresult{2.0}") (buffer-string)))))

(ert-deftest latex-babel-test-inline-weave-evaluate ()
  "Weaving with evaluation fills inline results in the woven text only."
  (latex-babel-test-with-buffer
      (concat "\\begin{document}\n"
              "Value \\lbinline{elisp}{(* 2 21)}.\n"
              "Never \\lbinline[:eval never-export]{elisp}{(* 1 1)}.\n"
              "\\end{document}\n")
    (let ((before (buffer-string))
          (out (latex-babel-weave-string t)))
      (should (string-match-p (regexp-quote "(* 2 21)}\\lbresult{42}") out))
      (should-not (string-match-p (regexp-quote "(* 1 1)}\\lbresult") out))
      (should (equal (buffer-string) before)))))

;;; Polymode

(ert-deftest latex-babel-test-polymode ()
  "With polymode, code inside a minted block is in its language mode.
The host is `text-mode' here, so a broken TeX mode on the test machine
cannot make this test fail."
  (skip-unless (require 'polymode nil t))
  (let ((latex-babel-polymode-host-mode 'text-mode))
    (require 'latex-babel-polymode)
    (with-temp-buffer
      (insert "\\documentclass{article}\n\\begin{document}\nProse.\n"
              "\\begin{minted}{elisp}\n(+ 1 2)\n\\end{minted}\n"
              "More prose.\n\\end{document}\n")
      (poly-latex-babel-mode)
      (unwind-protect
          (progn
            (goto-char (point-min))
            (search-forward "(+ 1")
            (pm-set-buffer (point))
            (should (derived-mode-p 'emacs-lisp-mode))
            (goto-char (point-min))
            (search-forward "Prose")
            (pm-set-buffer (point))
            (should (derived-mode-p 'text-mode)))
        (set-buffer-modified-p nil)))))

(provide 'latex-babel-edit-inline-test)
;;; latex-babel-edit-inline-test.el ends here
