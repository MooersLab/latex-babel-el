;;; latex-babel-test.el --- ERT tests for latex-babel -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Run with "make test" from the repository root.  Each test builds a
;; small LaTeX buffer, puts point somewhere, and checks what latex-babel
;; does.  Tests that need Python are skipped when python3 is missing.
;;
;; This file also holds the helpers that the other test files share,
;; and the tests for running blocks, :file-mode and sections.

;;; Code:

(require 'ert)
(require 'latex-babel)
(require 'ob-emacs-lisp)
(require 'ob-shell)

(defmacro latex-babel-test-with-buffer (text &rest body)
  "Run BODY in a buffer that holds TEXT, with `latex-babel-mode' on.
The buffer stays in `fundamental-mode', because latex-babel does not
need a TeX major mode, and a broken TeX mode on the test machine must
not make every test fail.
Point starts where TEXT has the marker -!-, or at the start of the
buffer when there is no marker.  Confirmation prompts are off."
  (declare (indent 1) (debug t))
  `(with-temp-buffer
     (latex-babel-mode 1)
     (insert ,text)
     (goto-char (point-min))
     (if (search-forward "-!-" nil t)
         (replace-match "")
       (goto-char (point-min)))
     (let ((latex-babel-confirm-evaluate nil))
       ,@body)))

(defmacro latex-babel-test-in-temp-dir (&rest body)
  "Run BODY with `default-directory' set to a new temporary folder."
  (declare (indent 0) (debug t))
  (let ((dir (make-symbol "dir")))
    `(let* ((,dir (file-name-as-directory (make-temp-file "lb-tangle" t)))
            (default-directory ,dir))
       (unwind-protect (progn ,@body)
         (delete-directory ,dir t)))))

(defun latex-babel-test--file-string (file)
  "Return the contents of FILE."
  (with-temp-buffer
    (insert-file-contents file)
    (buffer-string)))

(defconst latex-babel-test--square
  "%#+name: square\n%#+header: :var x=2\n\\begin{minted}{elisp}\n(* x x)\n\\end{minted}\n"
  "A named block that squares its argument x.")

(defvar latex-babel-test--counter 0
  "A counter that test blocks raise, to tell runs apart.")

(defun latex-babel-test--python-p ()
  "Return non-nil when a Python interpreter is available."
  (executable-find (if (boundp 'org-babel-python-command)
                       org-babel-python-command
                     "python3")))

;;; Parsing

(ert-deftest latex-babel-test-parse-minted ()
  "A minted block with a name and headers is read correctly."
  (latex-babel-test-with-buffer
      "Text.\n%#+name: answer\n%#+header: :results output\n%#+header: :session s1\n\\begin{minted}[linenos]{python}\n  print(42)-!-\n\\end{minted}\nMore text.\n"
    (let ((b (latex-babel-block-at-point)))
      (should b)
      (should (equal (latex-babel-block-lang b) "python"))
      (should (equal (latex-babel-block-name b) "answer"))
      (should (equal (latex-babel-block-body b) "print(42)"))
      (should (equal (latex-babel-block-env b) "minted"))
      (should (equal (latex-babel-block-header-string b)
                     ":results output :session s1")))))

(ert-deftest latex-babel-test-parse-lstlisting ()
  "The language of an lstlisting block comes from language=."
  (latex-babel-test-with-buffer
      "\\begin{lstlisting}[caption=Demo, language=Python]\nprint(1)-!-\n\\end{lstlisting}\n"
    (should (equal (latex-babel-block-lang (latex-babel-block-at-point))
                   "python"))))

(ert-deftest latex-babel-test-parse-lbsrc-and-alias ()
  "An lbsrc block with minted style names maps to org-babel names."
  (latex-babel-test-with-buffer
      "\\begin{lbsrc}{elisp}\n(+ 1 2)-!-\n\\end{lbsrc}\n"
    (should (equal (latex-babel-block-lang (latex-babel-block-at-point))
                   "emacs-lisp"))))

(ert-deftest latex-babel-test-parse-lang-header ()
  "A :lang header gives the language of a Verbatim block."
  (latex-babel-test-with-buffer
      "%#+header: :lang sh\n\\begin{Verbatim}\necho hi-!-\n\\end{Verbatim}\n"
    (should (equal (latex-babel-block-lang (latex-babel-block-at-point))
                   "sh"))))

(ert-deftest latex-babel-test-point-on-header-line ()
  "Point on a header comment line counts as inside the block."
  (latex-babel-test-with-buffer
      "%#+name: x-!-\n\\begin{minted}{python}\npass\n\\end{minted}\n"
    (should (equal (latex-babel-block-name (latex-babel-block-at-point)) "x"))))

(ert-deftest latex-babel-test-point-outside-block ()
  "Point after a block is not inside it."
  (latex-babel-test-with-buffer
      "\\begin{minted}{python}\npass\n\\end{minted}\nPlain text-!- here.\n"
    (should-not (latex-babel-block-at-point))))

(ert-deftest latex-babel-test-other-environments-ignored ()
  "Environments that are not source blocks are ignored."
  (latex-babel-test-with-buffer
      "\\begin{itemize}\n\\item one-!-\n\\end{itemize}\n"
    (should-not (latex-babel-block-at-point))))

(ert-deftest latex-babel-test-map-src-blocks ()
  "All blocks in the buffer are visited in order."
  (latex-babel-test-with-buffer
      "\\begin{minted}{python}\na\n\\end{minted}\n\\begin{lbsrc}{bash}\nb\n\\end{lbsrc}\n"
    (should (equal (latex-babel-map-src-blocks #'latex-babel-block-body)
                   '("a" "b")))))

;;; Running and results

(ert-deftest latex-babel-test-execute-elisp-value ()
  "An Emacs Lisp block returns its value and inserts results."
  (latex-babel-test-with-buffer
      "%#+name: sum\n\\begin{minted}{elisp}\n(* 6 7)-!-\n\\end{minted}\nAfter.\n"
    (should (equal (latex-babel-execute-src-block) 42))
    (should (equal (buffer-string)
                   "%#+name: sum\n\\begin{minted}{elisp}\n(* 6 7)\n\\end{minted}\n%#+RESULTS: sum\n\\begin{lbresults}\n42\n\\end{lbresults}\nAfter.\n"))))

(ert-deftest latex-babel-test-execute-replaces-old-result ()
  "Running a block twice leaves one results region."
  (latex-babel-test-with-buffer
      "\\begin{minted}{elisp}\n(+ 1 1)-!-\n\\end{minted}\n\n%#+RESULTS:\n\\begin{lbresults}\nold\n\\end{lbresults}\nAfter.\n"
    (latex-babel-execute-src-block)
    (should (equal (buffer-string)
                   "\\begin{minted}{elisp}\n(+ 1 1)\n\\end{minted}\n\n%#+RESULTS:\n\\begin{lbresults}\n2\n\\end{lbresults}\nAfter.\n"))))

(ert-deftest latex-babel-test-execute-shell-output ()
  "A shell block with :results output captures standard output."
  (latex-babel-test-with-buffer
      "%#+header: :results output\n\\begin{minted}{bash}\necho hello\necho world-!-\n\\end{minted}\n"
    (latex-babel-execute-src-block)
    (should (string-match-p "\\\\begin{lbresults}\nhello\nworld\n\\\\end{lbresults}"
                            (buffer-string)))))

(ert-deftest latex-babel-test-literal-var ()
  "A literal :var value reaches the backend."
  (latex-babel-test-with-buffer
      "%#+header: :var n=5\n\\begin{minted}{elisp}\n(* n 2)-!-\n\\end{minted}\n"
    (should (equal (latex-babel-execute-src-block) 10))))

(ert-deftest latex-babel-test-missing-var-name ()
  "A :var reference to a name that does not exist gives a clear error."
  (latex-babel-test-with-buffer
      "%#+header: :var n=other\n\\begin{minted}{elisp}\nn-!-\n\\end{minted}\n"
    (should-error (latex-babel-execute-src-block) :type 'user-error)))

(ert-deftest latex-babel-test-results-silent ()
  "With :results silent the buffer does not change."
  (latex-babel-test-with-buffer
      "%#+header: :results silent\n\\begin{minted}{elisp}\n(+ 2 2)-!-\n\\end{minted}\n"
    (let ((before (buffer-string)))
      (should (equal (latex-babel-execute-src-block) 4))
      (should (equal (buffer-string) before)))))

(ert-deftest latex-babel-test-eval-never ()
  "With :eval never the block does not run."
  (latex-babel-test-with-buffer
      "%#+header: :eval never\n\\begin{minted}{elisp}\n(error \"ran\")-!-\n\\end{minted}\n"
    (should-error (latex-babel-execute-src-block) :type 'user-error)))

(ert-deftest latex-babel-test-unknown-language ()
  "A language without a backend gives a clear error."
  (latex-babel-test-with-buffer
      "\\begin{minted}{nosuchlang}\nx-!-\n\\end{minted}\n"
    (should-error (latex-babel-execute-src-block) :type 'user-error)))

(ert-deftest latex-babel-test-remove-result ()
  "Removing results restores the original text."
  (latex-babel-test-with-buffer
      "\\begin{minted}{elisp}\n(+ 1 1)-!-\n\\end{minted}\nAfter.\n"
    (let ((before (buffer-string)))
      (latex-babel-execute-src-block)
      (should-not (equal (buffer-string) before))
      (latex-babel-remove-result)
      (should (equal (buffer-string) before)))))

(ert-deftest latex-babel-test-malformed-results-refused ()
  "Results without a closing \\end line are never overwritten."
  (latex-babel-test-with-buffer
      "\\begin{minted}{elisp}\n1-!-\n\\end{minted}\n%#+RESULTS:\n\\begin{lbresults}\nno end here\n"
    (should-error (latex-babel-execute-src-block) :type 'user-error)))

(ert-deftest latex-babel-test-navigation ()
  "Next and previous commands move between blocks."
  (latex-babel-test-with-buffer
      "Intro.\n\\begin{minted}{python}\na\n\\end{minted}\nMiddle.\n\\begin{lbsrc}{bash}\nb\n\\end{lbsrc}\n"
    (latex-babel-next-src-block)
    (should (looking-at "\\\\begin{minted}"))
    (latex-babel-next-src-block)
    (should (looking-at "\\\\begin{lbsrc}"))
    (latex-babel-previous-src-block)
    (should (looking-at "\\\\begin{minted}"))))

(ert-deftest latex-babel-test-python-output ()
  "A Python block with :results output works through ob-python."
  (skip-unless (latex-babel-test--python-p))
  (require 'ob-python)
  (latex-babel-test-with-buffer
      "%#+header: :results output\n\\begin{minted}{python}\nx = 21\nprint(x * 2)-!-\n\\end{minted}\n"
    (latex-babel-execute-src-block)
    (should (string-match-p "\\\\begin{lbresults}\n42\n\\\\end{lbresults}"
                            (buffer-string)))))

(ert-deftest latex-babel-test-python-session ()
  "Two Python blocks share state through :session."
  (skip-unless (latex-babel-test--python-p))
  (require 'ob-python)
  (latex-babel-test-with-buffer
      "%#+header: :session lbtest :results output\n\\begin{minted}{python}\ny = 7\n\\end{minted}\n\n%#+header: :session lbtest :results output\n\\begin{minted}{python}\nprint(y * 6)\n\\end{minted}\n"
    (unwind-protect
        (progn
          (latex-babel-next-src-block)
          (forward-line 1)
          (latex-babel-execute-src-block)
          (latex-babel-next-src-block)
          (forward-line 1)
          (latex-babel-execute-src-block)
          (should (string-match-p "\\\\begin{lbresults}\n42\n\\\\end{lbresults}"
                                  (buffer-string))))
      (let ((buf (get-buffer "*lbtest*")))
        (when buf
          (let ((kill-buffer-query-functions nil))
            (kill-buffer buf)))))))

(ert-deftest latex-babel-test-ctrl-c-ctrl-c-fallback ()
  "Outside a block, C-c C-c runs the command it had before."
  (latex-babel-test-with-buffer
      "Plain text-!-.\n"
    (let* ((called nil)
           (parent (make-sparse-keymap)))
      (define-key parent (kbd "C-c C-c") (lambda () (interactive) (setq called t)))
      (use-local-map parent)
      (latex-babel-ctrl-c-ctrl-c)
      (should called))))

;;; Regression tests from the 2026-12-15 maintainability review
;;
;; Each test below guards against a bug that the review found and that
;; was fixed by using one :eval test (`latex-babel-eval-allowed-p') in
;; every runner and by running inline calls in reading order.

(defvar latex-babel-test--inline-log nil
  "Values that the inline calls of a test pushed, newest first.")

(ert-deftest latex-babel-test-regression-inline-order ()
  "Inline calls in a buffer run in reading order, top to bottom.
With a :session, later calls may use values from earlier ones, so the
order matters."
  (setq latex-babel-test--inline-log nil)
  (latex-babel-test-with-buffer
      (concat "First \\lbinline{elisp}{(progn (push 1 latex-babel-test--inline-log) 1)}.\n"
              "Second \\lbinline{elisp}{(progn (push 2 latex-babel-test--inline-log) 2)}.\n")
    (latex-babel-execute-inline-buffer)
    (should (equal (reverse latex-babel-test--inline-log) '(1 2)))))

(ert-deftest latex-babel-test-regression-property-eval-never ()
  "A file-wide :eval never makes `latex-babel-execute-buffer' skip blocks.
A block that sets :eval yes itself still runs."
  (latex-babel-test-with-buffer
      (concat "%#+PROPERTY: header-args :eval never\n"
              "\\begin{lbsrc}{elisp}\n(+ 1 2)\n\\end{lbsrc}\n"
              "Text.\n"
              "%#+header: :eval yes\n"
              "\\begin{lbsrc}{elisp}\n(+ 20 22)\n\\end{lbsrc}\n")
    (latex-babel-execute-buffer)
    (should-not (string-match-p "^3$" (buffer-string)))
    (should (string-match-p "^42$" (buffer-string)))))

(ert-deftest latex-babel-test-regression-inline-eval-never ()
  "An inline call with :eval never is skipped by `latex-babel-execute-buffer'.
Blocks and other inline calls still run."
  (latex-babel-test-with-buffer
      (concat "\\begin{lbsrc}{elisp}\n(+ 1 2)\n\\end{lbsrc}\n"
              "Skip \\lbinline[:eval never]{elisp}{(* 1 1)}.\n"
              "Run \\lbinline{elisp}{(* 6 7)}.\n")
    (latex-babel-execute-buffer)
    (let ((text (buffer-string)))
      (should (string-match-p "^3$" text))
      (should-not (string-match-p (regexp-quote "(* 1 1)}\\lbresult") text))
      (should (string-match-p (regexp-quote "(* 6 7)}\\lbresult{42}") text)))))

(ert-deftest latex-babel-test-regression-block-without-language ()
  "A block without a language does not stop `latex-babel-execute-buffer'.
A plain Verbatim block is a source block to the parser but has no
language, so there is nothing to run.  The run skips it, as weaving
does, and the blocks below it still run.  Fixed in step 2 of the
second maintainability review."
  (latex-babel-test-with-buffer
      (concat "\\begin{Verbatim}\nplain text\n\\end{Verbatim}\n\n"
              "\\begin{lbsrc}{elisp}\n(+ 1 2)\n\\end{lbsrc}\n")
    (latex-babel-execute-buffer)
    (should (string-match-p "^3$" (buffer-string)))))

(ert-deftest latex-babel-test-block-runnable-p ()
  "One rule decides which blocks a buffer-wide run includes.
The run commands use the :eval context and weaving the :export
context; only :export skips :results none."
  (latex-babel-test-with-buffer
      (concat "%#+PROPERTY: header-args:python :eval never\n"
              "\\begin{Verbatim}\nplain\n\\end{Verbatim}\n"
              "\\begin{lbsrc}{elisp}\n1\n\\end{lbsrc}\n"
              "%#+header: :eval no-export\n\\begin{lbsrc}{elisp}\n2\n\\end{lbsrc}\n"
              "%#+header: :results none\n\\begin{lbsrc}{elisp}\n3\n\\end{lbsrc}\n"
              "\\begin{minted}{python}\n4\n\\end{minted}\n")
    (let ((runs (latex-babel-map-src-blocks
                 (lambda (b)
                   (list (latex-babel-block-runnable-p b :eval)
                         (latex-babel-block-runnable-p b :export))))))
      (should (equal (mapcar (lambda (r) (mapcar (lambda (x) (and x t)) r)) runs)
                     '((nil nil)      ; no language
                       (t t)          ; plain block
                       (t nil)        ; :eval no-export
                       (t nil)        ; :results none, skipped on export only
                       (nil nil)))))))  ; :eval never from %#+PROPERTY

(ert-deftest latex-babel-test-weave-and-run-share-one-loop ()
  "Weaving runs the same blocks, CALL lines and inline calls as a run.
A block without a language, a CALL line and an inline call each take
part in both, through `latex-babel-execute-range'."
  (latex-babel-test-with-buffer
      (concat "\\begin{Verbatim}\nplain\n\\end{Verbatim}\n"
              "%#+name: two\n\\begin{lbsrc}{elisp}\n2\n\\end{lbsrc}\n"
              "%#+CALL: two()\n"
              "Inline \\lbinline{elisp}{(* 6 7)}.\n")
    (should (= (latex-babel-execute-range nil nil :export) 3))
    (should (string-match-p (regexp-quote "\\lbresult{42}") (buffer-string)))
    (should (string-match-p "RESULTS: two()" (buffer-string)))))

(ert-deftest latex-babel-test-raw-params-order ()
  "Header arguments merge in one order, weakest to strongest.
File-wide lines lose to header-args:LANG lines, which lose to the
block's own headers, which lose to extra parameters.  Processed
parameters keep the same winners."
  (latex-babel-test-with-buffer
      (concat "%#+PROPERTY: header-args :results output :exports both :session a\n"
              "%#+PROPERTY: header-args:emacs-lisp :exports code :session b\n"
              "%#+header: :session c\n"
              "\\begin{lbsrc}{elisp}\n(+ 1 2)-!-\n\\end{lbsrc}\n")
    (let* ((block (latex-babel-block-at-point))
           (raw (latex-babel-block-raw-params block '((:cache . "yes"))))
           (processed (latex-babel-process-params block '((:cache . "yes")))))
      (dolist (params (list raw processed))
        (should (member "output" (split-string (cdr (assq :results params)))))
        (should (equal (cdr (assq :exports params)) "code"))
        (should (equal (cdr (assq :session params)) "c"))
        (should (equal (cdr (assq :cache params)) "yes"))))))

(ert-deftest latex-babel-test-map-src-blocks-editing ()
  "The editing walker still visits every block when FN shrinks a block.
FN replaces each body with one short line and then writes results.
A walker that jumped to the old end of the block would land past the
next blocks and skip them."
  (latex-babel-test-with-buffer
      (concat "\\begin{lbsrc}{elisp}\n"
              (mapconcat (lambda (_) ";; filler line") (number-sequence 1 20) "\n")
              "\n(+ 1 2)\n\\end{lbsrc}\n"
              "\\begin{lbsrc}{elisp}\n(+ 1 1)\n\\end{lbsrc}\n"
              "\\begin{lbsrc}{elisp}\n(* 6 7)\n\\end{lbsrc}\n")
    (let ((seen (latex-babel-map-src-blocks-editing
                 (lambda (block)
                   (let ((body (car (last (split-string (latex-babel-block-body block) "\n")))))
                     (delete-region (latex-babel-block-body-begin block)
                                    (latex-babel-block-body-end block))
                     (goto-char (latex-babel-block-body-begin block))
                     (insert body "\n")
                     body)))))
      (should (equal seen '("(+ 1 2)" "(+ 1 1)" "(* 6 7)")))
      (should-not (string-match-p "filler" (buffer-string)))
      ;; Running every block afterwards writes each result once.
      (latex-babel-execute-buffer)
      (latex-babel-execute-buffer)
      (should (= 3 (how-many "^%#\\+RESULTS:" (point-min) (point-max))))
      (dolist (v '("3" "2" "42"))
        (should (string-match-p (concat "^" v "$") (buffer-string)))))))

(ert-deftest latex-babel-test-indent-round-trip ()
  "A block whose first line is indented more than the rest round-trips.
The parser, the edit buffer and detangle all use the indentation that
every line shares, so putting the same code back changes nothing."
  (latex-babel-test-with-buffer
      (concat "\\begin{lbsrc}{python}\n"
              "      x = 1\n"
              "    y = 2\n"
              "\n"
              "    \tz = 3-!-\n"
              "\\end{lbsrc}\n")
    (let* ((before (buffer-string))
           (block (latex-babel-block-at-point)))
      (should (equal (latex-babel-block-body block) "  x = 1\ny = 2\n\n\tz = 3"))
      (should (equal (latex-babel-common-indent "\t  a\n\t b\n\n\tc") "\t"))
      ;; Detangle writes the code back the same way.
      (latex-babel--replace-block-body block (latex-babel-block-body block))
      (should (equal (buffer-string) before))
      ;; So does the edit buffer.
      (goto-char (point-min))
      (search-forward "y = 2")
      (let ((doc (current-buffer))
            (buf (latex-babel-edit-src-block)))
        (with-current-buffer buf
          (should (equal (buffer-string) "  x = 1\ny = 2\n\n\tz = 3"))
          (latex-babel-edit-exit))
        (with-current-buffer doc
          (should (equal (buffer-string) before)))))))

;;; :file-mode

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

(defconst latex-babel-test--sections
  (concat "\\section{One}\n"
          "\\begin{minted}{elisp}\n(+ 1 0)\n\\end{minted}\n"
          "\\subsection{One A}\n"
          "\\begin{minted}{elisp}\n(+ 2 0)-!-\n\\end{minted}\n"
          "\\section{Two}\n"
          "\\begin{minted}{elisp}\n(+ 3 0)\n\\end{minted}\n")
  "A document with two sections, the first with a subsection.")

;;; Sections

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

(provide 'latex-babel-test)
;;; latex-babel-test.el ends here
