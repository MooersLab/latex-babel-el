;;; latex-babel-results-test.el --- ERT tests for result formatting -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Phase 2 tests for tables, lists, raw LaTeX, files and figures.

;;; Code:

(require 'ert)
(require 'latex-babel-test)

;;; Pure formatters

(ert-deftest latex-babel-test-escape ()
  "LaTeX special characters are escaped."
  (should (equal (latex-babel-escape "50% of a_b & {c} #1 $2 ~ ^ \\")
                 "50\\% of a\\_b \\& \\{c\\} \\#1 \\$2 \\textasciitilde{} \\textasciicircum{} \\textbackslash{}")))

(ert-deftest latex-babel-test-tabular-with-header ()
  "A table whose second row is hline gets a header and booktabs rules."
  (should (equal (latex-babel-table-to-tabular '(("name" "n") hline ("a" 1) ("b_2" 20)))
                 "\\begin{tabular}{lr}\n\\toprule\nname & n \\\\\n\\midrule\na & 1 \\\\\nb\\_2 & 20 \\\\\n\\bottomrule\n\\end{tabular}")))

(ert-deftest latex-babel-test-tabular-without-header ()
  "A table without a header row has no midrule."
  (should (equal (latex-babel-table-to-tabular '((1 2) (3 4)))
                 "\\begin{tabular}{rr}\n\\toprule\n1 & 2 \\\\\n3 & 4 \\\\\n\\bottomrule\n\\end{tabular}")))

(ert-deftest latex-babel-test-tabular-colnames-and-float ()
  "A :colnames list adds a header, and :caption adds a table float."
  (let ((out (latex-babel-table-to-tabular
              '((1 2))
              '((:colnames . ("x" "y")) (:caption . "Data") (:label . "tab:data")))))
    (should (string-prefix-p "\\begin{table}[htbp]\n\\centering\n\\begin{tabular}{rr}\n\\toprule\nx & y \\\\\n\\midrule\n1 & 2 \\\\" out))
    (should (string-suffix-p "\\caption{Data}\n\\label{tab:data}\n\\end{table}" out))))

(ert-deftest latex-babel-test-ragged-table-padded ()
  "Short rows are padded with empty cells."
  (should (string-match-p "a & b \\\\\\\\\nc &  \\\\\\\\"
                          (latex-babel-table-to-tabular '(("a" "b") ("c"))))))

(ert-deftest latex-babel-test-format-file ()
  "Files become includegraphics, input or VerbatimInput."
  (should (equal (latex-babel-format-file "fig.png" '((:width . "0.5\\linewidth")))
                 "\\includegraphics[width=0.5\\linewidth]{fig.png}"))
  (should (equal (latex-babel-format-file "part.tex" nil) "\\input{part}"))
  (should (equal (latex-babel-format-file "log.txt" nil) "\\VerbatimInput{log.txt}"))
  (should (string-match-p "\\`\\\\begin{figure}\\[htbp\\]\n\\\\centering\n\\\\includegraphics{a.pdf}\n\\\\caption{A plot}\n\\\\end{figure}\\'"
                          (latex-babel-format-file "a.pdf" '((:caption . "A plot"))))))

;;; End to end in a buffer

(ert-deftest latex-babel-test-elisp-table-result ()
  "An Emacs Lisp list of lists becomes a tabular below the block."
  (latex-babel-test-with-buffer
      "%#+name: t1\n\\begin{minted}{elisp}\n'((\"a\" \"b\") hline (1 2))-!-\n\\end{minted}\n"
    (latex-babel-execute-src-block)
    (should (equal (buffer-string)
                   "%#+name: t1\n\\begin{minted}{elisp}\n'((\"a\" \"b\") hline (1 2))\n\\end{minted}\n%#+RESULTS: t1\n\\begin{tabular}{rr}\n\\toprule\na & b \\\\\n\\midrule\n1 & 2 \\\\\n\\bottomrule\n\\end{tabular}\n"))
    ;; Running again replaces the table instead of stacking a second one.
    (latex-babel-execute-src-block)
    (should (= 1 (how-many "begin{tabular}" (point-min) (point-max))))))

(ert-deftest latex-babel-test-table-in-float-replaced ()
  "A table float with a nested tabular is replaced as one region."
  (latex-babel-test-with-buffer
      "%#+header: :caption Squares\n\\begin{minted}{elisp}\n(mapcar (lambda (i) (list i (* i i))) '(1 2 3))-!-\n\\end{minted}\nAfter.\n"
    (latex-babel-execute-src-block)
    (latex-babel-execute-src-block)
    (should (= 1 (how-many "begin{table}" (point-min) (point-max))))
    (should (string-suffix-p "\\end{table}\nAfter.\n" (buffer-string)))))

(ert-deftest latex-babel-test-raw-latex-result ()
  "With :results raw the text goes in between comment fences."
  (latex-babel-test-with-buffer
      "%#+header: :results raw\n\\begin{minted}{elisp}\n\"\\\\textbf{bold}\"-!-\n\\end{minted}\nAfter.\n"
    (latex-babel-execute-src-block)
    (latex-babel-execute-src-block)
    (should (string-suffix-p "%#+RESULTS:\n%#+begin_raw_results\n\\textbf{bold}\n%#+end_raw_results\nAfter.\n"
                             (buffer-string)))
    (should (= 1 (how-many "begin_raw_results" (point-min) (point-max))))))

(ert-deftest latex-babel-test-list-result ()
  "With :results list a Lisp list becomes itemize."
  (latex-babel-test-with-buffer
      "%#+header: :results list\n\\begin{minted}{elisp}\n'(\"one\" \"two\")-!-\n\\end{minted}\n"
    (latex-babel-execute-src-block)
    (should (string-match-p "\\\\begin{itemize}\n\\\\item one\n\\\\item two\n\\\\end{itemize}"
                            (buffer-string)))))

(ert-deftest latex-babel-test-file-result-written ()
  "With :results file the value is written to the file and linked."
  (let* ((dir (make-temp-file "lb-test" t))
         (default-directory (file-name-as-directory dir)))
    (unwind-protect
        (latex-babel-test-with-buffer
            "%#+header: :results file :file out.txt\n\\begin{minted}{elisp}\n\"hello file\"-!-\n\\end{minted}\nAfter.\n"
          (latex-babel-execute-src-block)
          (latex-babel-execute-src-block)
          (should (equal (with-temp-buffer
                           (insert-file-contents (expand-file-name "out.txt" dir))
                           (buffer-string))
                         "hello file"))
          (should (string-suffix-p "%#+RESULTS:\n\\VerbatimInput{out.txt}\nAfter.\n"
                                   (buffer-string))))
      (delete-directory dir t))))

(ert-deftest latex-babel-test-python-figure ()
  "A Python block that saves a figure gets a figure float."
  (skip-unless (latex-babel-test--python-p))
  (require 'ob-python)
  (let* ((dir (make-temp-file "lb-test" t))
         (default-directory (file-name-as-directory dir)))
    (unwind-protect
        (latex-babel-test-with-buffer
            "%#+header: :results file graphics :file plot.png :width 0.6\\linewidth\n%#+header: :caption A test plot :label fig:test\n\\begin{minted}{python}\nopen('plot.png', 'wb').write(b'not really a png')-!-\n\\end{minted}\n"
          (latex-babel-execute-src-block)
          (should (file-exists-p (expand-file-name "plot.png" dir)))
          (should (string-match-p
                   "\\\\includegraphics\\[width=0.6\\\\linewidth\\]{plot.png}\n\\\\caption{A test plot}\n\\\\label{fig:test}\n\\\\end{figure}"
                   (buffer-string))))
      (delete-directory dir t))))

(ert-deftest latex-babel-test-python-table-result ()
  "A Python list of lists becomes a tabular."
  (skip-unless (latex-babel-test--python-p))
  (require 'ob-python)
  (latex-babel-test-with-buffer
      "\\begin{minted}{python}\nreturn [[1, 2], [3, 4]]-!-\n\\end{minted}\n"
    (latex-babel-execute-src-block)
    (should (string-match-p "1 & 2 \\\\\\\\\n3 & 4 \\\\\\\\" (buffer-string)))))

(provide 'latex-babel-results-test)
;;; latex-babel-results-test.el ends here
