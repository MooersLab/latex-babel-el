;;; latex-babel-lob-test.el --- ERT tests for the Library of Babel -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Tests for latex-babel-lob.el: ingesting LaTeX and Org files into the
;; Library of Babel, and looking names up there last.

;;; Code:

(require 'ert)
(require 'latex-babel-test)

;;; Library of Babel

(ert-deftest latex-babel-test-library-of-babel-tex ()
  "Blocks from an ingested LaTeX file serve :var, CALL lines and \\lbcall."
  (let ((org-babel-library-of-babel nil))
    (latex-babel-test-with-buffer
        "%#+name: lob-triple\n%#+header: :var n=1\n\\begin{minted}{elisp}\n(* 3 n)\n\\end{minted}\n\\begin{minted}{elisp}\n0\n\\end{minted}\n"
      (should (= (latex-babel-lob-ingest) 1)))
    (should (assq 'lob-triple org-babel-library-of-babel))
    (latex-babel-test-with-buffer
        (concat "%#+header: :var x=lob-triple(n=5)\n\\begin{minted}{elisp}\n(+ x 1)-!-\n\\end{minted}\n"
                "%#+CALL: lob-triple(n=2)\n"
                "Inline \\lbcall{lob-triple(n=4)}.\n")
      (should (= (latex-babel-execute-src-block) 16))
      (latex-babel-execute-buffer)
      (should (string-match-p "RESULTS: lob-triple(n=2)\n\\\\begin{lbresults}\n6\n" (buffer-string)))
      (should (string-search "\\lbcall{lob-triple(n=4)}\\lbresult{12}" (buffer-string))))))

(ert-deftest latex-babel-test-library-of-babel-tex-file ()
  "Ingesting a LaTeX file that is not open leaves no buffer behind."
  (let* ((org-babel-library-of-babel nil)
         (dir (make-temp-file "lb-lob" t))
         (file (expand-file-name "lib.tex" dir)))
    (unwind-protect
        (progn
          (with-temp-file file
            (insert "%#+name: lob-double\n\\begin{minted}{elisp}\n(* 2 21)\n\\end{minted}\n"))
          (should (= (latex-babel-lob-ingest file) 1))
          (should (assq 'lob-double org-babel-library-of-babel))
          (should-not (find-buffer-visiting file)))
      (delete-directory dir t))))

(ert-deftest latex-babel-test-library-of-babel-org ()
  "Blocks from an Org file come through `org-babel-lob-ingest'."
  (let ((org-babel-library-of-babel nil))
    (latex-babel-test-in-temp-dir
      (with-temp-file "lib.org"
        (insert "#+name: lob-greet\n#+begin_src emacs-lisp :var who=\"you\"\n(concat \"hi \" who)\n#+end_src\n"))
      (should (= (latex-babel-lob-ingest (expand-file-name "lib.org")) 1))
      (latex-babel-test-with-buffer "%#+CALL: lob-greet(who=\"Ada\")-!-\n"
        (should (equal (latex-babel-execute-call-line) "hi Ada"))))))

(ert-deftest latex-babel-test-document-wins-over-library ()
  "A block in the document hides a library block with the same name."
  (let ((org-babel-library-of-babel nil))
    (latex-babel-test-with-buffer
        "%#+name: dup\n\\begin{minted}{elisp}\n\"library\"\n\\end{minted}\n"
      (latex-babel-lob-ingest))
    (latex-babel-test-with-buffer
        "%#+name: dup\n\\begin{minted}{elisp}\n\"document\"\n\\end{minted}\n%#+CALL: dup()-!-\n"
      (should (equal (latex-babel-execute-call-line) "document")))))

(provide 'latex-babel-lob-test)
;;; latex-babel-lob-test.el ends here
