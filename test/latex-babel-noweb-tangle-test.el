;;; latex-babel-noweb-tangle-test.el --- ERT tests for noweb and tangling -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Tests for noweb expansion, :noweb-ref, tangling to files, link
;; comments, :comments org, jumping from tangled code back to the
;; document, and detangling.  Tangling tests work in a temporary folder.

;;; Code:

(require 'ert)
(require 'latex-babel-test)

;;; Noweb

(ert-deftest latex-babel-test-noweb-expansion ()
  "A <<name>> reference pulls in the body of the named block."
  (latex-babel-test-with-buffer
      "%#+name: setup\n\\begin{minted}{elisp}\n(setq lb-a 20)\n\\end{minted}\n\n%#+header: :noweb yes\n\\begin{minted}{elisp}\n(progn\n  <<setup>>\n  (+ lb-a 22))-!-\n\\end{minted}\n"
    (should (equal (latex-babel-execute-src-block) 42))))

(ert-deftest latex-babel-test-noweb-off-by-default ()
  "Without :noweb yes, the reference stays literal text."
  (latex-babel-test-with-buffer
      "%#+name: setup\n\\begin{minted}{elisp}\n1\n\\end{minted}\n\n\\begin{minted}{elisp}\n\"<<setup>>\"-!-\n\\end{minted}\n"
    (should (equal (latex-babel-execute-src-block) "<<setup>>"))))

(ert-deftest latex-babel-test-noweb-prefix ()
  "Text before a reference repeats on every inserted line."
  (latex-babel-test-with-buffer
      "%#+name: two\n\\begin{minted}{python}\na = 1\nb = 2\n\\end{minted}\n"
    (should (equal (latex-babel-expand-noweb "def f():\n    <<two>>\n    return a + b")
                   "def f():\n    a = 1\n    b = 2\n    return a + b"))))

(ert-deftest latex-babel-test-noweb-ref-concatenation ()
  "Blocks that share a :noweb-ref are joined in buffer order."
  (latex-babel-test-with-buffer
      "%#+header: :noweb-ref steps\n\\begin{minted}{python}\nx = 1\n\\end{minted}\n\n%#+header: :noweb-ref steps\n\\begin{minted}{python}\nx += 1\n\\end{minted}\n"
    (should (equal (latex-babel-expand-noweb "<<steps>>\nprint(x)")
                   "x = 1\nx += 1\nprint(x)"))))

(ert-deftest latex-babel-test-noweb-nested ()
  "A referenced block's own references expand when its :noweb allows it."
  (latex-babel-test-with-buffer
      "%#+name: inner\n\\begin{minted}{elisp}\n7\n\\end{minted}\n\n%#+name: outer\n%#+header: :noweb yes\n\\begin{minted}{elisp}\n(* 6 <<inner>>)\n\\end{minted}\n\n%#+header: :noweb yes\n\\begin{minted}{elisp}\n<<outer>>-!-\n\\end{minted}\n"
    (should (equal (latex-babel-execute-src-block) 42))))

(ert-deftest latex-babel-test-noweb-call ()
  "A <<name()>> reference inserts the result of running the block."
  (latex-babel-test-with-buffer
      "%#+name: answer\n%#+header: :var n=1\n\\begin{minted}{elisp}\n(* n 21)\n\\end{minted}\n\n%#+header: :noweb yes\n\\begin{minted}{elisp}\n(+ <<answer(n=2)>> 0)-!-\n\\end{minted}\n"
    (should (equal (latex-babel-execute-src-block) 42))))

(ert-deftest latex-babel-test-noweb-cycle ()
  "Blocks that include each other give a clear error."
  (latex-babel-test-with-buffer
      "%#+name: a\n%#+header: :noweb yes\n\\begin{minted}{elisp}\n<<b>>\n\\end{minted}\n\n%#+name: b\n%#+header: :noweb yes\n\\begin{minted}{elisp}\n<<a>>-!-\n\\end{minted}\n"
    (should-error (latex-babel-execute-src-block) :type 'user-error)))

(ert-deftest latex-babel-test-noweb-missing ()
  "A reference to an unknown name gives a clear error."
  (latex-babel-test-with-buffer
      "%#+header: :noweb yes\n\\begin{minted}{elisp}\n<<nothing>>-!-\n\\end{minted}\n"
    (should-error (latex-babel-execute-src-block) :type 'user-error)))

(ert-deftest latex-babel-test-noweb-tangle-only ()
  "With :noweb tangle, references expand when tangling but not when running."
  (latex-babel-test-with-buffer
      "%#+name: v\n\\begin{minted}{elisp}\n5\n\\end{minted}\n\n%#+header: :noweb tangle\n\\begin{minted}{elisp}\n\"<<v>>\"-!-\n\\end{minted}\n"
    (should (equal (latex-babel-execute-src-block) "<<v>>"))))

(ert-deftest latex-babel-test-noweb-cache-hash ()
  "Changing an included block changes the cache hash of the includer."
  (latex-babel-test-with-buffer
      "%#+name: part\n\\begin{minted}{elisp}\n1\n\\end{minted}\n\n%#+header: :noweb yes :cache yes\n\\begin{minted}{elisp}\n(+ <<part>> 1)\n\\end{minted}\n"
    (goto-char (point-min))
    (latex-babel-next-src-block 2)
    (forward-line 1)
    (should (equal (latex-babel-execute-src-block) 2))
    (goto-char (point-min))
    (forward-line 2)
    (delete-char 1)
    (insert "5")
    (latex-babel-next-src-block 1)
    (forward-line 1)
    (should (equal (latex-babel-execute-src-block) 6))))

;;; Tangling

(ert-deftest latex-babel-test-tangle-basic ()
  "Blocks go to their target files in buffer order."
  (latex-babel-test-in-temp-dir
    (latex-babel-test-with-buffer
        "%#+header: :tangle out.py\n\\begin{minted}{python}\nimport sys\n\\end{minted}\nText.\n\\begin{minted}{python}\nnot = 'tangled'\n\\end{minted}\n%#+header: :tangle out.py\n\\begin{minted}{python}\nprint(sys.argv)\n\\end{minted}\n%#+header: :tangle run.sh\n\\begin{minted}{bash}\necho hi\n\\end{minted}\n"
      (let ((files (latex-babel-tangle)))
        (should (equal (mapcar #'file-name-nondirectory files) '("out.py" "run.sh")))
        (should (equal (latex-babel-test--file-string "out.py")
                       "import sys\n\nprint(sys.argv)\n"))
        (should (equal (latex-babel-test--file-string "run.sh") "echo hi\n"))))))

(ert-deftest latex-babel-test-tangle-yes-uses-document-name ()
  "With :tangle yes the file takes the document name and language extension."
  (latex-babel-test-in-temp-dir
    (with-current-buffer (latex-babel-find-file-plain (expand-file-name "paper.tex"))
      (insert "%#+PROPERTY: header-args:elisp :tangle yes\n\\begin{minted}{elisp}\n(message \"hi\")\n\\end{minted}\n")
      (unwind-protect
          (progn
            (latex-babel-tangle)
            (should (equal (latex-babel-test--file-string "paper.el") "(message \"hi\")\n")))
        (set-buffer-modified-p nil)
        (kill-buffer)))))

(ert-deftest latex-babel-test-tangle-noweb-and-var ()
  "Tangling expands noweb and writes :var assignments."
  (require 'ob-python)
  (latex-babel-test-in-temp-dir
    (latex-babel-test-with-buffer
        "%#+name: helper\n\\begin{minted}{python}\ndef sq(v):\n    return v * v\n\\end{minted}\n\n%#+header: :tangle t.py :noweb yes :var n=4\n\\begin{minted}{python}\n<<helper>>\nprint(sq(n))\n\\end{minted}\n"
      (latex-babel-tangle)
      (let ((text (latex-babel-test--file-string "t.py")))
        (should (string-match-p "^n=4$" text))
        (should (string-match-p "def sq(v):\n    return v \\* v\nprint(sq(n))" text))))))

(ert-deftest latex-babel-test-tangle-mkdirp-and-shebang ()
  ":mkdirp creates folders and :shebang makes the file executable."
  (latex-babel-test-in-temp-dir
    (latex-babel-test-with-buffer
        "%#+header: :tangle bin/hello :mkdirp yes :shebang #!/bin/sh\n\\begin{minted}{bash}\necho hello\n\\end{minted}\n"
      (latex-babel-tangle)
      (should (equal (latex-babel-test--file-string "bin/hello") "#!/bin/sh\necho hello\n"))
      (should (file-executable-p "bin/hello")))))

(ert-deftest latex-babel-test-tangle-missing-dir ()
  "Without :mkdirp a missing folder is an error, not a silent failure."
  (latex-babel-test-in-temp-dir
    (latex-babel-test-with-buffer
        "%#+header: :tangle nodir/x.sh\n\\begin{minted}{bash}\necho\n\\end{minted}\n"
      (should-error (latex-babel-tangle) :type 'user-error))))

(ert-deftest latex-babel-test-tangle-comments-and-detangle ()
  "Link comments let an edit in the tangled file flow back to the document."
  (latex-babel-test-in-temp-dir
    (let ((doc (expand-file-name "doc.tex")))
      (with-temp-file doc
        (insert "%#+PROPERTY: header-args:python :tangle code.py :comments link\n"
                "%#+name: first\n\\begin{minted}{python}\n    x = 1\n\\end{minted}\n\n"
                "\\begin{minted}{python}\nprint(x)\n\\end{minted}\n"))
      (let ((doc-buf (latex-babel-find-file-plain doc)))
        (unwind-protect
            (progn
              (with-current-buffer doc-buf
                (latex-babel-tangle))
              (let ((text (latex-babel-test--file-string "code.py")))
                (should (string-match-p "^# \\[latex-babel\\] begin: doc.tex :: first$" text))
                (should (string-match-p "^# \\[latex-babel\\] end: doc.tex :: #2$" text)))
              ;; Edit the tangled file and copy the change back.
              (with-current-buffer (find-file-noselect (expand-file-name "code.py"))
                (goto-char (point-min))
                (search-forward "x = 1")
                (replace-match "x = 41\nx += 1")
                (should (= (latex-babel-detangle) 2))
                (set-buffer-modified-p nil)
                (kill-buffer))
              (with-current-buffer doc-buf
                (should (string-match-p
                         "\\\\begin{minted}{python}\n    x = 41\n    x \\+= 1\n\\\\end{minted}"
                         (buffer-string)))
                (should (string-match-p "\\\\begin{minted}{python}\nprint(x)\n\\\\end{minted}"
                                        (buffer-string)))))
          (with-current-buffer doc-buf (set-buffer-modified-p nil))
          (kill-buffer doc-buf))))))

(ert-deftest latex-babel-test-tangle-file-batch ()
  "The batch entry point tangles a file on disk."
  (latex-babel-test-in-temp-dir
    (with-temp-file "b.tex"
      (insert "%#+header: :tangle b.sh\n\\begin{minted}{bash}\necho batch\n\\end{minted}\n"))
    (let ((files (latex-babel-tangle-file "b.tex")))
      (unwind-protect
          (should (equal (latex-babel-test--file-string "b.sh") "echo batch\n"))
        (when (get-file-buffer (expand-file-name "b.tex"))
          (kill-buffer (get-file-buffer (expand-file-name "b.tex")))))
      (should (= (length files) 1)))))

;;; :comments org and jumping back to the document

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

(provide 'latex-babel-noweb-tangle-test)
;;; latex-babel-noweb-tangle-test.el ends here
