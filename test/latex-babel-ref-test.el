;;; latex-babel-ref-test.el --- ERT tests for :var references and header defaults -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Phase 2 tests for :var lookups, tabular parsing and file-wide
;; %#+PROPERTY: header-args lines.

;;; Code:

(require 'ert)
(require 'latex-babel-test)

(ert-deftest latex-babel-test-parse-tabular ()
  "A booktabs tabular body is read into rows with a header hline."
  (should (equal (latex-babel-parse-tabular
                  "\n\\toprule\nname & n \\\\\n\\midrule\nA\\&B & 1 \\\\\n\\textbf{c} & 2.5 \\\\ % note\n\\bottomrule\n")
                 '(("name" "n") hline ("A&B" 1) ("c" 2.5)))))

(ert-deftest latex-babel-test-split-ref ()
  "A reference splits into name, arguments and index."
  (should (equal (latex-babel--split-ref "blk(n=3, m=4)[1:2,0]")
                 '("blk" "n=3, m=4" "1:2,0")))
  (should (equal (latex-babel--split-ref "data") '("data" nil nil))))

(ert-deftest latex-babel-test-var-from-block ()
  "A :var reference to a named block runs that block."
  (latex-babel-test-with-buffer
      "%#+name: six\n\\begin{minted}{elisp}\n(* 2 3)\n\\end{minted}\n\n%#+header: :var x=six\n\\begin{minted}{elisp}\n(* x 7)-!-\n\\end{minted}\n"
    (should (equal (latex-babel-execute-src-block) 42))))

(ert-deftest latex-babel-test-var-from-block-with-args ()
  "Arguments in a reference override the called block's :var values."
  (latex-babel-test-with-buffer
      "%#+name: square\n%#+header: :var n=2\n\\begin{minted}{elisp}\n(* n n)\n\\end{minted}\n\n%#+header: :var x=square(n=5)\n\\begin{minted}{elisp}\nx-!-\n\\end{minted}\n"
    (should (equal (latex-babel-execute-src-block) 25))))

(ert-deftest latex-babel-test-var-from-tabular ()
  "A :var reference to a named tabular reads its rows.
With :colnames no the header is kept as data and the rule is dropped, as in Org."
  (latex-babel-test-with-buffer
      "%#+name: data\n\\begin{tabular}{lr}\n\\toprule\nk & v \\\\\n\\midrule\na & 1 \\\\\nb & 2 \\\\\n\\bottomrule\n\\end{tabular}\n\n%#+header: :var d=data :colnames no\n\\begin{minted}{elisp}\nd-!-\n\\end{minted}\n"
    (should (equal (latex-babel-execute-src-block)
                   '(("k" "v") ("a" 1) ("b" 2))))))

(ert-deftest latex-babel-test-var-from-named-table-float ()
  "A name above a table float finds the tabular inside it."
  (latex-babel-test-with-buffer
      "%#+name: data\n\\begin{table}\n\\centering\n\\begin{tabular}{rr}\n1 & 2 \\\\\n3 & 4 \\\\\n\\end{tabular}\n\\end{table}\n\n%#+header: :var d=data[1,0]\n\\begin{minted}{elisp}\nd-!-\n\\end{minted}\n"
    (should (equal (latex-babel-execute-src-block) 3))))

(ert-deftest latex-babel-test-var-from-results ()
  "A :var reference can read a named results region."
  (latex-babel-test-with-buffer
      "%#+RESULTS: old\n\\begin{lbresults}\n17\n\\end{lbresults}\n\n%#+header: :var x=old\n\\begin{minted}{elisp}\n(1+ x)-!-\n\\end{minted}\n"
    (should (equal (latex-babel-execute-src-block) 18))))

(ert-deftest latex-babel-test-var-cycle ()
  "Blocks that refer to each other give a clear error."
  (latex-babel-test-with-buffer
      "%#+name: a\n%#+header: :var x=b\n\\begin{minted}{elisp}\nx\n\\end{minted}\n\n%#+name: b\n%#+header: :var y=a\n\\begin{minted}{elisp}\ny-!-\n\\end{minted}\n"
    (should-error (latex-babel-execute-src-block) :type 'user-error)))

(ert-deftest latex-babel-test-var-string-literal ()
  "A quoted string is a literal and is not looked up."
  (latex-babel-test-with-buffer
      "%#+header: :var s=\"hi there\"\n\\begin{minted}{elisp}\n(upcase s)-!-\n\\end{minted}\n"
    (should (equal (latex-babel-execute-src-block) "HI THERE"))))

(ert-deftest latex-babel-test-python-var-table ()
  "A tabular passed to Python arrives as a list of lists."
  (skip-unless (latex-babel-test--python-p))
  (require 'ob-python)
  (latex-babel-test-with-buffer
      "%#+name: nums\n\\begin{tabular}{rr}\n1 & 2 \\\\\n3 & 4 \\\\\n\\end{tabular}\n\n%#+header: :var t=nums :results output\n\\begin{minted}{python}\nprint(sum(sum(r) for r in t))-!-\n\\end{minted}\n"
    (latex-babel-execute-src-block)
    (should (string-match-p "\\\\begin{lbresults}\n10\n\\\\end{lbresults}" (buffer-string)))))

;;; File-wide header arguments

(ert-deftest latex-babel-test-buffer-header-args ()
  "PROPERTY lines are read for all languages and for one language."
  (latex-babel-test-with-buffer
      "%#+PROPERTY: header-args :results silent\n%#+PROPERTY: header-args:python :session main\n%#+PROPERTY: header-args:elisp :var n=4\n"
    (should (equal (latex-babel-buffer-header-args) ":results silent"))
    (should (equal (latex-babel-buffer-header-args "python") ":session main"))
    (should (equal (latex-babel-buffer-header-args "emacs-lisp") ":var n=4"))))

(ert-deftest latex-babel-test-buffer-header-args-apply ()
  "File-wide defaults apply, and the block's own arguments win."
  (latex-babel-test-with-buffer
      "%#+PROPERTY: header-args:elisp :var n=4 :results silent\n\\begin{minted}{elisp}\n(* n 10)\n\\end{minted}\n\n%#+header: :var n=5\n\\begin{minted}{elisp}\n(* n 10)\n\\end{minted}\n"
    (latex-babel-next-src-block)
    (forward-line 1)
    (let ((before (buffer-string)))
      (should (equal (latex-babel-execute-src-block) 40))
      (should (equal (buffer-string) before)))
    (latex-babel-next-src-block)
    (forward-line 1)
    (should (equal (latex-babel-execute-src-block) 50))))

(ert-deftest latex-babel-test-execute-buffer ()
  "All blocks run, and blocks with :eval never are skipped."
  (latex-babel-test-with-buffer
      "\\begin{minted}{elisp}\n(+ 1 1)\n\\end{minted}\n\n%#+header: :eval never\n\\begin{minted}{elisp}\n(error \"no\")\n\\end{minted}\n\n\\begin{minted}{elisp}\n(+ 2 2)\n\\end{minted}\n"
    (latex-babel-execute-buffer)
    (should (= 2 (how-many "RESULTS" (point-min) (point-max))))
    (should (string-match-p "lbresults}\n4\n" (buffer-string)))))

(provide 'latex-babel-ref-test)
;;; latex-babel-ref-test.el ends here
