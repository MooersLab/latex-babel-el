;;; latex-babel-tools-test.el --- ERT tests for latex-babel-tools.el -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Tests for latex-babel-tools.el: going to, marking and splitting
;; blocks, block info and header checks, completion and templates.

;;; Code:

(require 'ert)
(require 'latex-babel-test)

;;; Navigation, checks, completion and templates

(ert-deftest latex-babel-test-goto-and-mark ()
  "A block can be found by name, and its code marked."
  (latex-babel-test-with-buffer
      "%#+name: b1\n\\begin{minted}{elisp}\n1\n\\end{minted}\n%#+name: b2\n\\begin{minted}{elisp}\n(list 2\n 3)\n\\end{minted}\n"
    (latex-babel-goto-named-src-block "b2")
    (should (looking-at "\\\\begin{minted}{elisp}\n(list 2"))
    (should-error (latex-babel-goto-named-src-block "nope") :type 'user-error)
    (latex-babel-mark-block)
    (should (equal (buffer-substring (region-beginning) (region-end)) "(list 2\n 3)\n"))))

(ert-deftest latex-babel-test-demarcate-block ()
  "Splitting a block keeps the header lines on both halves and the name on the first."
  (latex-babel-test-with-buffer
      "%#+name: two\n%#+header: :results output\n\\begin{minted}[linenos]{elisp}\n(princ 1)\n-!-(princ 2)\n\\end{minted}\n"
    (latex-babel-demarcate-block)
    (should (equal (buffer-string)
                   "%#+name: two\n%#+header: :results output\n\\begin{minted}[linenos]{elisp}\n(princ 1)\n\\end{minted}\n\n%#+header: :results output\n\\begin{minted}[linenos]{elisp}\n(princ 2)\n\\end{minted}\n"))
    (should (= 2 (length (latex-babel-map-src-blocks #'identity))))
    (should-not (latex-babel-block-name (latex-babel-block-at-point)))))

(ert-deftest latex-babel-test-check-block ()
  "Unknown header arguments and :results words are reported."
  (latex-babel-test-with-buffer
      "%#+header: :reslts output :results outptu :caption Fine\n\\begin{minted}{elisp}\n1-!-\n\\end{minted}\n"
    (let ((problems (latex-babel-check-src-block)))
      (should (member "Unknown header argument :reslts" problems))
      (should (member "Unknown value outptu for :results" problems))
      (should (= (length problems) 2))))
  (latex-babel-test-with-buffer
      "%#+header: :results output :session s :wrap center\n\\begin{minted}{elisp}\n1-!-\n\\end{minted}\n"
    (should-not (latex-babel-check-src-block))))

(ert-deftest latex-babel-test-block-info ()
  "The info text names the block and lists its header arguments."
  (latex-babel-test-with-buffer
      "%#+PROPERTY: header-args :exports both\n%#+name: info\n%#+header: :results output\n\\begin{minted}{elisp}\n1-!-\n\\end{minted}\n"
    (let ((text (latex-babel-src-block-info-string (latex-babel-block-at-point))))
      (should (string-match-p "^Name: +info$" text))
      (should (string-match-p "^Language: +emacs-lisp$" text))
      (should (string-match-p "^  :results +output replace$" text))
      (should (string-match-p "^  :exports +both$" text))
      (should (string-match-p "^Problems: +none found$" text)))))

(ert-deftest latex-babel-test-completion-at-point ()
  "Header names complete after a colon and :results values after :results."
  (latex-babel-test-with-buffer
      "%#+header: :res-!-\n\\begin{minted}{elisp}\n1\n\\end{minted}\n"
    (let ((c (latex-babel-completion-at-point)))
      (should c)
      (should (equal (buffer-substring (nth 0 c) (nth 1 c)) ":res"))
      (should (member ":results" (nth 2 c)))
      (should (member ":caption" (nth 2 c)))))
  (latex-babel-test-with-buffer
      "%#+header: :results out-!-\n\\begin{minted}{elisp}\n1\n\\end{minted}\n"
    (let ((c (latex-babel-completion-at-point)))
      (should (member "output" (nth 2 c)))))
  (latex-babel-test-with-buffer "Plain text-!-.\n"
    (should-not (latex-babel-completion-at-point))))

(ert-deftest latex-babel-test-insert-header-arg ()
  "A header argument goes on a new line above the \\begin line."
  (latex-babel-test-with-buffer
      "%#+name: x\n\\begin{minted}{elisp}\n1-!-\n\\end{minted}\n"
    (latex-babel-insert-header-arg "results" "output")
    (should (equal (buffer-string)
                   "%#+name: x\n%#+header: :results output\n\\begin{minted}{elisp}\n1\n\\end{minted}\n"))))

(ert-deftest latex-babel-test-insert-src-block ()
  "The template writes the language as each environment expects."
  (latex-babel-test-with-buffer ""
    (latex-babel-insert-src-block "python" "fit")
    (insert "x = 1")
    (should (equal (buffer-string)
                   "%#+name: fit\n\\begin{minted}{python}\nx = 1\n\\end{minted}\n"))
    (should (equal (latex-babel-block-lang (latex-babel-block-at-point)) "python")))
  (latex-babel-test-with-buffer ""
    (latex-babel-insert-src-block "python" "" "lstlisting")
    (should (equal (buffer-string) "\\begin{lstlisting}[language=python]\n\n\\end{lstlisting}\n")))
  (latex-babel-test-with-buffer ""
    (latex-babel-insert-src-block "sh" nil "Verbatim")
    (should (equal (latex-babel-block-lang (latex-babel-block-at-point)) "sh"))))

(provide 'latex-babel-tools-test)
;;; latex-babel-tools-test.el ends here
