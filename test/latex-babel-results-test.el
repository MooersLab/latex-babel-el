;;; latex-babel-results-test.el --- ERT tests for result formatting -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Tests for latex-babel-results.el: tables, lists, raw LaTeX, files
;; and figures, :wrap, :results append and prepend, :results drawer
;; and :file-desc.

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

;;; :wrap

(ert-deftest latex-babel-test-wrap-spec ()
  ":wrap gives an environment and an optional argument."
  (should (equal (latex-babel-wrap-spec '((:wrap))) (cons "lbresults" nil)))
  (should (equal (latex-babel-wrap-spec '((:wrap . "center"))) (cons "center" nil)))
  (should (equal (latex-babel-wrap-spec '((:wrap . "minted python")))
                 (cons "minted" "python")))
  (should (equal (latex-babel-wrap-spec '((:wrap . "minted[frame=single]{python}")))
                 (cons "minted" "[frame=single]{python}")))
  (should-not (latex-babel-wrap-spec '((:results . "output")))))

(ert-deftest latex-babel-test-wrap-text-result ()
  ":wrap ENV ARG puts text results in that environment, and a rerun replaces them."
  (latex-babel-test-with-buffer
      "%#+header: :results output :wrap minted python\n\\begin{minted}{elisp}\n(princ \"x = 1\")-!-\n\\end{minted}\nAfter.\n"
    (latex-babel-execute-src-block)
    (latex-babel-execute-src-block)
    (should (string-suffix-p
             "\\end{minted}\n%#+RESULTS:\n\\begin{minted}{python}\nx = 1\n\\end{minted}\nAfter.\n"
             (buffer-string)))
    ;; The wrapped results are not taken for a second source block.
    (should (= 1 (length (latex-babel-map-src-blocks #'identity))))))

(ert-deftest latex-babel-test-wrap-bare-and-options ()
  "A bare :wrap uses the results environment, and [ ] options are kept."
  (latex-babel-test-with-buffer
      "%#+header: :wrap\n\\begin{minted}{elisp}\n\"hi\"-!-\n\\end{minted}\n"
    (latex-babel-execute-src-block)
    (should (string-suffix-p "%#+RESULTS:\n\\begin{lbresults}\nhi\n\\end{lbresults}\n"
                             (buffer-string))))
  (latex-babel-test-with-buffer
      "%#+header: :wrap Verbatim[frame=single]\n\\begin{minted}{elisp}\n\"hi\"-!-\n\\end{minted}\n"
    (latex-babel-execute-src-block)
    (should (string-suffix-p "%#+RESULTS:\n\\begin{Verbatim}[frame=single]\nhi\n\\end{Verbatim}\n"
                             (buffer-string)))))

(ert-deftest latex-babel-test-wrap-table ()
  ":wrap around a table keeps the tabular inside the environment."
  (latex-babel-test-with-buffer
      "%#+header: :wrap center\n\\begin{minted}{elisp}\n'((1 2) (3 4))-!-\n\\end{minted}\nAfter.\n"
    (latex-babel-execute-src-block)
    (latex-babel-execute-src-block)
    (should (string-suffix-p
             "%#+RESULTS:\n\\begin{center}\n\\begin{tabular}{rr}\n\\toprule\n1 & 2 \\\\\n3 & 4 \\\\\n\\bottomrule\n\\end{tabular}\n\\end{center}\nAfter.\n"
             (buffer-string)))))

;;; :results append and prepend

(ert-deftest latex-babel-test-append-text ()
  ":results append adds lines inside the same results environment."
  (latex-babel-test-with-buffer
      "%#+header: :results output append\n\\begin{minted}{elisp}\n(princ \"run\")-!-\n\\end{minted}\nAfter.\n"
    (latex-babel-execute-src-block)
    (latex-babel-execute-src-block)
    (latex-babel-execute-src-block)
    (should (string-suffix-p
             "%#+RESULTS:\n\\begin{lbresults}\nrun\nrun\nrun\n\\end{lbresults}\nAfter.\n"
             (buffer-string)))))

(ert-deftest latex-babel-test-prepend-order ()
  ":results prepend puts the newest results first."
  (latex-babel-test-with-buffer
      "%#+header: :results output prepend\n\\begin{minted}{elisp}\n(princ (number-to-string (setq lb-test-n (1+ lb-test-n))))-!-\n\\end{minted}\n"
    (defvar lb-test-n)
    (let ((lb-test-n 0))
      (latex-babel-execute-src-block)
      (latex-babel-execute-src-block)
      (latex-babel-execute-src-block))
    (should (string-suffix-p "\\begin{lbresults}\n3\n2\n1\n\\end{lbresults}\n"
                             (buffer-string)))))

(ert-deftest latex-babel-test-append-table-rows ()
  "Appending a table with the same columns adds its rows to the old table."
  (latex-babel-test-with-buffer
      "%#+header: :results table append\n\\begin{minted}{elisp}\n'((\"a\" \"b\") hline (1 2))-!-\n\\end{minted}\n"
    (latex-babel-execute-src-block)
    (latex-babel-execute-src-block)
    (should (string-suffix-p
             "%#+RESULTS:\n\\begin{tabular}{rr}\n\\toprule\na & b \\\\\n\\midrule\n1 & 2 \\\\\n1 & 2 \\\\\n\\bottomrule\n\\end{tabular}\n"
             (buffer-string)))
    ;; The joined results still read back as one table.
    (goto-char (point-max))
    (search-backward "\\begin{tabular}")
    (should (equal (latex-babel-read-results-at-point)
                   '(("a" "b") hline (1 2) (1 2))))))

(ert-deftest latex-babel-test-merge-results-mixed ()
  "Results of different kinds are joined between raw fences."
  (should (equal (latex-babel-merge-results
                  "\\includegraphics{a.png}" "\\begin{lbresults}\nx\n\\end{lbresults}" 'append)
                 "%#+begin_raw_results\n\\includegraphics{a.png}\n\\begin{lbresults}\nx\n\\end{lbresults}\n%#+end_raw_results"))
  ;; A third result joins the same fences instead of nesting new ones.
  (should (equal (latex-babel-merge-results
                  "%#+begin_raw_results\nA\nB\n%#+end_raw_results" "\\input{c}" 'prepend)
                 "%#+begin_raw_results\n\\input{c}\nA\nB\n%#+end_raw_results"))
  ;; Tables with other columns are not mixed into one tabular.
  (should (string-prefix-p "%#+begin_raw_results\n\\begin{tabular}{r}"
                           (latex-babel-merge-results
                            "\\begin{tabular}{r}\n\\toprule\n1 \\\\\n\\bottomrule\n\\end{tabular}"
                            "\\begin{tabular}{rr}\n\\toprule\n1 & 2 \\\\\n\\bottomrule\n\\end{tabular}"
                            'append))))

(ert-deftest latex-babel-test-append-then-replace ()
  "Joined results are one region, so a plain run replaces all of them."
  (latex-babel-test-with-buffer
      "%#+header: :results output append\n\\begin{minted}{elisp}\n(princ \"a\")-!-\n\\end{minted}\nAfter.\n"
    (latex-babel-execute-src-block)
    (latex-babel-execute-src-block)
    (goto-char (point-min))
    (search-forward "append")
    (replace-match "replace")
    (latex-babel-execute-src-block)
    (should (string-suffix-p "%#+RESULTS:\n\\begin{lbresults}\na\n\\end{lbresults}\nAfter.\n"
                             (buffer-string)))))

;;; :results drawer and :file-desc

(ert-deftest latex-babel-test-results-drawer ()
  ":results drawer writes the text between raw fences, like raw."
  (latex-babel-test-with-buffer
      "%#+header: :results drawer\n\\begin{minted}{elisp}\n\"\\\\emph{hi}\"-!-\n\\end{minted}\n"
    (latex-babel-execute-src-block)
    (should (string-suffix-p
             "%#+RESULTS:\n%#+begin_raw_results\n\\emph{hi}\n%#+end_raw_results\n"
             (buffer-string)))))

(ert-deftest latex-babel-test-file-desc-caption ()
  ":file-desc becomes the caption unless :caption is given."
  (should (equal (latex-babel-format-file "a.png" '((:file-desc . "A plot")))
                 "\\begin{figure}[htbp]\n\\centering\n\\includegraphics{a.png}\n\\caption{A plot}\n\\end{figure}"))
  (should (string-match-p "caption{Own}"
                          (latex-babel-format-file
                           "a.png" '((:file-desc . "A plot") (:caption . "Own"))))))

(provide 'latex-babel-results-test)
;;; latex-babel-results-test.el ends here
