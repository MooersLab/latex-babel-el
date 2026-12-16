;;; latex-babel-weave-test.el --- ERT tests for weaving and compiling -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Phase 5 tests: the woven file, :exports, noweb on export, the
;; AUCTeX command, and a real latexmk run when latexmk is installed.

;;; Code:

(require 'ert)
(require 'latex-babel-test)

(defconst latex-babel-test--weave-doc
  (concat
   "\\documentclass{article}\n"
   "%#+PROPERTY: header-args :results output\n"
   "\\begin{document}\n"
   "%#+name: a\n"
   "\\begin{lbsrc}{elisp}\n(princ 1)\n\\end{lbsrc}\n"
   "%#+RESULTS: a\n\\begin{lbresults}\n1\n\\end{lbresults}\n"
   "Between.\n"
   "%#+header: :exports results\n"
   "\\begin{lbsrc}{elisp}\n(princ 2)\n\\end{lbsrc}\n"
   "%#+RESULTS:\n\\begin{lbresults}\n2\n\\end{lbresults}\n"
   "%#+header: :exports both\n"
   "\\begin{lbsrc}{elisp}\n(princ 3)\n\\end{lbsrc}\n"
   "%#+RESULTS:\n\\begin{lbresults}\n3\n\\end{lbresults}\n"
   "%#+header: :exports none\n"
   "\\begin{lbsrc}{elisp}\n(princ 4)\n\\end{lbsrc}\n"
   "%#+RESULTS:\n\\begin{lbresults}\n4\n\\end{lbresults}\n"
   "% An ordinary comment stays.\n"
   "\\end{document}\n")
  "A document with one block for each :exports value.")

(defun latex-babel-test--woven-body (text)
  "Return TEXT without the first line, which names the source file."
  (substring text (1+ (string-match "\n" text))))

(ert-deftest latex-babel-test-weave-exports ()
  "Each :exports value keeps the right parts, and %#+ lines go away."
  (latex-babel-test-with-buffer latex-babel-test--weave-doc
    (let ((out (latex-babel-test--woven-body (latex-babel-weave-string))))
      (should (equal out
                     (concat
                      "\\documentclass{article}\n"
                      "\\begin{document}\n"
                      "\\begin{lbsrc}{elisp}\n(princ 1)\n\\end{lbsrc}\n"
                      "Between.\n"
                      "\\begin{lbresults}\n2\n\\end{lbresults}\n"
                      "\\begin{lbsrc}{elisp}\n(princ 3)\n\\end{lbsrc}\n"
                      "\\begin{lbresults}\n3\n\\end{lbresults}\n"
                      "% An ordinary comment stays.\n"
                      "\\end{document}\n")))
      (should-not latex-babel-weave-warnings))))

(ert-deftest latex-babel-test-weave-does-not-change-document ()
  "Weaving leaves the document buffer as it was."
  (latex-babel-test-with-buffer latex-babel-test--weave-doc
    (latex-babel-weave-string)
    (should (equal (buffer-string) latex-babel-test--weave-doc))))

(ert-deftest latex-babel-test-weave-raw-and-table-results ()
  "Raw results lose their fences and tables stay whole."
  (latex-babel-test-with-buffer
      (concat "%#+header: :exports results :results raw\n"
              "\\begin{minted}{elisp}\n\"x\"\n\\end{minted}\n"
              "%#+RESULTS:\n%#+begin_raw_results\n\\textbf{x}\n%#+end_raw_results\n"
              "%#+header: :exports results\n"
              "\\begin{minted}{elisp}\n'((1 2))\n\\end{minted}\n"
              "%#+RESULTS:\n\\begin{tabular}{rr}\n\\toprule\n1 & 2 \\\\\n\\bottomrule\n\\end{tabular}\n")
    (should (equal (latex-babel-test--woven-body (latex-babel-weave-string))
                   "\\textbf{x}\n\\begin{tabular}{rr}\n\\toprule\n1 & 2 \\\\\n\\bottomrule\n\\end{tabular}\n"))))

(ert-deftest latex-babel-test-weave-missing-results-warning ()
  "A block that should show results but has none gives a warning."
  (latex-babel-test-with-buffer
      "%#+name: lonely\n%#+header: :exports results\n\\begin{minted}{elisp}\n1\n\\end{minted}\n"
    (latex-babel-weave-string)
    (should (equal (length latex-babel-weave-warnings) 1))
    (should (string-match-p "lonely has :exports results but no results"
                            (car latex-babel-weave-warnings)))))

(ert-deftest latex-babel-test-weave-text-returns-warnings ()
  "The internal weave returns its warnings instead of setting a variable."
  (latex-babel-test-with-buffer
      "%#+name: lonely\n%#+header: :exports results\n\\begin{minted}{elisp}\n1\n\\end{minted}\n"
    (let* ((latex-babel-weave-warnings 'untouched)
           (woven (latex-babel--weave-text nil nil)))
      (should (stringp (car woven)))
      (should (= 1 (length (cdr woven))))
      (should (eq latex-babel-weave-warnings 'untouched)))))

(ert-deftest latex-babel-test-weave-noweb-export ()
  "Noweb references expand with :noweb yes and vanish with strip-export."
  (latex-babel-test-with-buffer
      (concat "%#+name: setup\n%#+header: :exports none\n"
              "\\begin{minted}{python}\nimport os\n\\end{minted}\n"
              "%#+header: :noweb yes\n"
              "\\begin{minted}{python}\n<<setup>>\nprint(1)\n\\end{minted}\n"
              "%#+header: :noweb strip-export\n"
              "\\begin{minted}{python}\n<<setup>>\nprint(2)  # <<setup>>\n\\end{minted}\n"
              "%#+header: :noweb tangle\n"
              "\\begin{minted}{python}\n<<setup>>\n\\end{minted}\n")
    (should (equal (latex-babel-test--woven-body (latex-babel-weave-string))
                   (concat "\\begin{minted}{python}\nimport os\nprint(1)\n\\end{minted}\n"
                           "\\begin{minted}{python}\nprint(2)  # \n\\end{minted}\n"
                           "\\begin{minted}{python}\n<<setup>>\n\\end{minted}\n")))))

(ert-deftest latex-babel-test-weave-evaluate-in-copy ()
  "With evaluation, results appear in the woven text but not in the document."
  (latex-babel-test-with-buffer
      (concat "%#+header: :exports both\n\\begin{minted}{elisp}\n(* 6 7)\n\\end{minted}\n"
              "%#+header: :exports both :eval no-export\n\\begin{minted}{elisp}\n(error \"no\")\n\\end{minted}\n")
    (let ((before (buffer-string))
          (out (latex-babel-weave-string t)))
      (should (string-match-p "\\\\begin{lbresults}\n42\n\\\\end{lbresults}" out))
      (should (equal (buffer-string) before))
      ;; The block with :eval no-export did not run, so it has no results.
      (should (= 1 (length latex-babel-weave-warnings))))))

(ert-deftest latex-babel-test-weave-writes-file ()
  "The woven file sits next to the document with the -woven suffix."
  (let* ((dir (file-name-as-directory (make-temp-file "lb-weave" t)))
         (doc (expand-file-name "paper.tex" dir)))
    (unwind-protect
        (progn
          (with-temp-file doc (insert latex-babel-test--weave-doc))
          (let ((out (latex-babel-weave-file doc)))
            (should (equal out (expand-file-name "paper-woven.tex" dir)))
            (should (string-prefix-p "% Woven by latex-babel from paper.tex."
                                     (with-temp-buffer (insert-file-contents out)
                                                       (buffer-string))))))
      (let ((buf (get-file-buffer doc)))
        (when buf (kill-buffer buf)))
      (delete-directory dir t))))

(ert-deftest latex-babel-test-weave-unknown-exports ()
  "A misspelled :exports value is an error."
  (latex-babel-test-with-buffer
      "%#+header: :exports bothh\n\\begin{minted}{elisp}\n1\n\\end{minted}\n"
    (should-error (latex-babel-weave-string) :type 'user-error)))

(ert-deftest latex-babel-test-latexmk-command-line ()
  "The latexmk command compiles the woven file under the document's name."
  (let ((latex-babel-latexmk-options "-pdf"))
    (should (equal (latex-babel-latexmk-command-line "/tmp/x/paper.tex")
                   "latexmk -pdf -jobname=paper paper-woven.tex"))))

(ert-deftest latex-babel-test-auctex-setup ()
  "The AUCTeX command and its expansions are added once."
  (unless (locate-library "tex")
    (ert-skip "AUCTeX not found; run make where-ess, or make test AUCTEX_DIR=/path/to/auctex"))
  (condition-case err
      (require 'tex)
    (error (ert-skip (format "AUCTeX did not load: %s" (error-message-string err)))))
  (let ((TeX-command-list (copy-sequence TeX-command-list))
        (TeX-expand-list (copy-sequence TeX-expand-list)))
    (latex-babel-auctex-setup)
    (latex-babel-auctex-setup)
    (should (= 1 (cl-count "LaTeX-Babel" TeX-command-list :key #'car :test #'equal)))
    (should (assoc "%(latex-babel-woven)" TeX-expand-list))))

(ert-deftest latex-babel-test-latexmk-end-to-end ()
  "A woven document compiles with latexmk to a PDF named after the document."
  (skip-unless (and (executable-find "latexmk") (executable-find "pdflatex")))
  (let* ((dir (file-name-as-directory (make-temp-file "lb-latexmk" t)))
         (doc (expand-file-name "demo.tex" dir))
         (sty (locate-file "latex-babel.sty" load-path)))
    (unwind-protect
        (progn
          (skip-unless sty)
          (copy-file sty dir)
          (with-temp-file doc
            (insert "\\documentclass{article}\n\\usepackage{latex-babel}\n\\begin{document}\n"
                    "%#+header: :exports both :results output\n"
                    "\\begin{lbsrc}{elisp}\n(princ (* 6 7))\n\\end{lbsrc}\n"
                    "\\end{document}\n"))
          (let ((latex-babel-confirm-evaluate nil)
                (latex-babel-latexmk-options "-pdf -interaction=nonstopmode"))
            (latex-babel-weave-file doc t)
            (let ((default-directory dir))
              (should (zerop (call-process-shell-command
                              (latex-babel-latexmk-command-line doc) nil nil))))
            (should (file-exists-p (expand-file-name "demo.pdf" dir)))
            (should (with-temp-buffer
                      (insert-file-contents (expand-file-name "demo-woven.tex" dir))
                      (search-forward "42" nil t)))))
      (let ((buf (get-file-buffer doc)))
        (when buf (kill-buffer buf)))
      (delete-directory dir t))))

(ert-deftest latex-babel-test-sty-file-and-copy ()
  "The style file ships beside the code and can be copied to a folder."
  (should (file-exists-p (latex-babel-sty-file)))
  (let ((dir (make-temp-file "lb-sty" t)))
    (unwind-protect
        (let ((target (latex-babel-copy-sty dir)))
          (should (file-exists-p target))
          (should (equal (with-temp-buffer (insert-file-contents target) (buffer-string))
                         (with-temp-buffer (insert-file-contents (latex-babel-sty-file))
                                           (buffer-string)))))
      (delete-directory dir t))))

(ert-deftest latex-babel-test-texinputs ()
  "TEXINPUTS puts the package folder first and keeps TeX's own path."
  (let ((dir (directory-file-name latex-babel--directory)))
    (with-environment-variables (("TEXINPUTS" nil))
      (should (equal (latex-babel--texinputs) (concat dir path-separator))))
    (with-environment-variables (("TEXINPUTS" (concat "/x" path-separator)))
      (should (equal (latex-babel--texinputs)
                     (concat dir path-separator "/x" path-separator))))))

(provide 'latex-babel-weave-test)
;;; latex-babel-weave-test.el ends here
