;;; latex-babel-tools-test.el --- ERT tests for the second parity phase -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Tests for :file-mode, :results drawer, :file-desc, running one
;; section, going to, marking and splitting blocks, block info and
;; header checks, completion and templates, the Library of Babel,
;; jumping from tangled code back to the document and :comments org.

;;; Code:

(require 'ert)
(require 'latex-babel-test)
(require 'latex-babel-noweb-tangle-test)

;;; :results drawer, :file-desc and :file-mode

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

(ert-deftest latex-babel-test-file-mode-value ()
  ":file-mode accepts integers and octal strings."
  (should (= (latex-babel-file-mode-value #o640) #o640))
  (should (= (latex-babel-file-mode-value 755) #o755))
  (should (= (latex-babel-file-mode-value "o600") #o600))
  (should (= (latex-babel-file-mode-value "#o644") #o644))
  (should-not (latex-babel-file-mode-value nil))
  (should-error (latex-babel-file-mode-value "rwx") :type 'user-error))

(ert-deftest latex-babel-test-file-mode-applied ()
  "A :file result gets the permissions that :file-mode gives."
  (latex-babel-test-in-temp-dir
    (latex-babel-test-with-buffer
        "%#+header: :results file :file out.txt :file-mode o600\n\\begin{minted}{elisp}\n\"data\"-!-\n\\end{minted}\n"
      (setq default-directory (file-name-as-directory (expand-file-name ".")))
      (latex-babel-execute-src-block)
      (should (file-exists-p "out.txt"))
      (should (= (file-modes "out.txt") #o600)))))

;;; Sections

(defconst latex-babel-test--sections
  (concat "\\section{One}\n"
          "\\begin{minted}{elisp}\n(+ 1 0)\n\\end{minted}\n"
          "\\subsection{One A}\n"
          "\\begin{minted}{elisp}\n(+ 2 0)-!-\n\\end{minted}\n"
          "\\section{Two}\n"
          "\\begin{minted}{elisp}\n(+ 3 0)\n\\end{minted}\n")
  "A document with two sections, the first with a subsection.")

(ert-deftest latex-babel-test-section-bounds ()
  "A section reaches to the next heading of the same or a higher level."
  (latex-babel-test-with-buffer latex-babel-test--sections
    ;; Point is in the subsection, so the bounds are those of One A.
    (let ((b (latex-babel-section-bounds)))
      (should (equal (buffer-substring (car b) (+ (car b) 11)) "\\subsection"))
      (should (equal (buffer-substring (cdr b) (+ (cdr b) 8)) "\\section")))
    (goto-char (point-min))
    (let ((b (latex-babel-section-bounds)))
      (should (= (car b) (point-min)))
      (should (string-prefix-p "\\section{Two}"
                               (buffer-substring (cdr b) (point-max)))))))

(ert-deftest latex-babel-test-execute-section ()
  "Running a section runs its blocks and its subsections, and no others."
  (latex-babel-test-with-buffer latex-babel-test--sections
    (goto-char (point-min))
    (forward-line 2)
    (should (= (latex-babel-execute-section) 2))
    (should (string-match-p "RESULTS:\n\\\\begin{lbresults}\n1\n" (buffer-string)))
    (should (string-match-p "RESULTS:\n\\\\begin{lbresults}\n2\n" (buffer-string)))
    (should-not (string-match-p "\n3\n\\\\end{lbresults}" (buffer-string)))))

;;; Going to, marking and splitting blocks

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

;;; Info and checks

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

;;; Completion and templates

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

;;; Tangling: :comments org and jumping back

(ert-deftest latex-babel-test-block-prose ()
  "The prose of a block is the paragraph right above it."
  (latex-babel-test-with-buffer
      (concat "Old paragraph.\n\n"
              "We fit a line\n% a private note\nto the data.\n\n"
              "%#+header: :tangle fit.py\n\\begin{minted}{python}\nfit()-!-\n\\end{minted}\n")
    (should (equal (latex-babel-block-prose (latex-babel-block-at-point))
                   "We fit a line\nto the data.")))
  (latex-babel-test-with-buffer
      "\\begin{minted}{elisp}\n1\n\\end{minted}\n\\begin{minted}{elisp}\n2-!-\n\\end{minted}\n"
    (should-not (latex-babel-block-prose (latex-babel-block-at-point)))))

(ert-deftest latex-babel-test-tangle-comments-org ()
  ":comments org copies the prose above a block into the tangled file."
  (latex-babel-test-in-temp-dir
    (latex-babel-test-with-buffer
        (concat "We print a greeting.\n\n"
                "%#+header: :tangle hi.py :comments org\n\\begin{minted}{python}\nprint(\"hi\")\n\\end{minted}\n"
                "Then a farewell.\n"
                "%#+header: :tangle hi.py :comments both\n\\begin{minted}{python}\nprint(\"bye\")\n\\end{minted}\n")
      (setq default-directory (file-name-as-directory (expand-file-name ".")))
      (latex-babel-tangle)
      (let ((text (latex-babel-test--file-string "hi.py")))
        (should (string-prefix-p "# We print a greeting.\nprint(\"hi\")\n" text))
        (should (string-match-p "# Then a farewell.\n# \\[latex-babel\\] begin: .* :: #2\nprint(\"bye\")\n" text))))))

(ert-deftest latex-babel-test-tangle-jump-to-source ()
  "From a line of tangled code, the jump lands on the same line in the document."
  (latex-babel-test-in-temp-dir
    (let ((doc (expand-file-name "doc.tex")))
      (with-temp-file doc
        (insert "%#+PROPERTY: header-args:python :tangle code.py :comments link\n"
                "%#+name: first\n\\begin{minted}{python}\nx = 1\ny = 2\n\\end{minted}\n\n"
                "\\begin{minted}{python}\nprint(x)\nprint(y)\n\\end{minted}\n"))
      (let ((doc-buf (latex-babel-find-file-plain doc)))
        (unwind-protect
            (progn
              (with-current-buffer doc-buf (latex-babel-tangle))
              (with-current-buffer (find-file-noselect (expand-file-name "code.py"))
                (unwind-protect
                    (progn
                      (goto-char (point-min))
                      (search-forward "print(y)")
                      (backward-char 2)
                      (latex-babel-tangle-jump-to-source)
                      (should (eq (current-buffer) doc-buf))
                      (should (looking-at "y)$"))
                      (should (equal (thing-at-point 'line t) "print(y)\n")))
                  (kill-buffer (get-file-buffer (expand-file-name "code.py")))))
              (with-current-buffer (find-file-noselect (expand-file-name "code.py"))
                (goto-char (point-min))
                (should-error (latex-babel-tangle-jump-to-source) :type 'user-error)
                (kill-buffer)))
          (kill-buffer doc-buf))))))

(provide 'latex-babel-tools-test)
;;; latex-babel-tools-test.el ends here
