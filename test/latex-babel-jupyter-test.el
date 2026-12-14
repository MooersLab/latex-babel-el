;;; latex-babel-jupyter-test.el --- ERT tests for Org-buffer languages such as Jupyter -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Jupyter blocks run in a temporary Org buffer and their Org text
;; results go into a minted org block.  Jupyter itself is not needed:
;; a stand-in backend called jupyter-fake behaves like emacs-jupyter's
;; synchronous path, and emacs-lisp is routed through the same path.

;;; Code:

(require 'ert)
(require 'latex-babel-test)

(defvar latex-babel-test--fake-calls nil
  "What the stand-in Jupyter backend saw, one entry per call.")

(defun org-babel-execute:jupyter-fake (body params)
  "Stand in for emacs-jupyter: return BODY as Org text, as its sync path does.
Record the major mode and the :async value from PARAMS."
  (let ((var (cl-find-if (lambda (p) (and (eq (car p) :var) (eq (cadr p) 'x)))
                         params)))
    (push (list :org (derived-mode-p 'org-mode)
                :async (cdr (assq :async params))
                :x (cddr var))
          latex-babel-test--fake-calls))
  ;; emacs-jupyter adds "raw", because its text is already Org.
  (nconc (cdr (assq :result-params params)) (list "raw"))
  (concat ": " body "\n[[file:./.ob-jupyter/plot.png]]"))

(ert-deftest latex-babel-test-jupyter-languages ()
  "jupyter and jupyter-LANG run in an Org buffer; other languages do not."
  (should (latex-babel-org-buffer-language-p "jupyter"))
  (should (latex-babel-org-buffer-language-p "jupyter-python"))
  (should-not (latex-babel-org-buffer-language-p "python"))
  (should-not (latex-babel-org-buffer-language-p "jupyterlab-thing"))
  (should-not (latex-babel-org-buffer-language-p nil)))

(ert-deftest latex-babel-test-jupyter-fake-block ()
  "A Jupyter-like block runs synchronously in Org and lands in minted org."
  (setq latex-babel-test--fake-calls nil)
  (latex-babel-test-with-buffer
      (concat "%#+name: n\n\\begin{lbsrc}{elisp}\n41\n\\end{lbsrc}\n"
              "%#+header: :lang jupyter-fake :session py :var x=n\n"
              "\\begin{minted}{python}\nprint(x)-!-\n\\end{minted}\n")
    (latex-babel-execute-src-block)
    (should (string-match-p
             (regexp-quote (concat "%#+RESULTS:\n\\begin{minted}{org}\n"
                                   ": print(x)\n[[file:./.ob-jupyter/plot.png]]\n"
                                   "\\end{minted}"))
             (buffer-string)))
    (let ((call (car latex-babel-test--fake-calls)))
      (should (plist-get call :org))
      (should (equal (plist-get call :async) "no"))
      (should (equal (plist-get call :x) 41)))))

(ert-deftest latex-babel-test-org-results-replaced-not-parsed ()
  "Running again replaces the minted org results, which are not a source block."
  (latex-babel-test-with-buffer
      "%#+header: :results value\n\\begin{lbsrc}{elisp}\n(list (list 1 2) (list 3 4))-!-\n\\end{lbsrc}\n"
    (let ((latex-babel-org-buffer-languages "\\`emacs-lisp\\'"))
      (latex-babel-execute-src-block)
      (goto-char (point-min))
      (search-forward "(list (list")
      (latex-babel-execute-src-block)
      (should (equal (buffer-string)
                     (concat "%#+header: :results value\n\\begin{lbsrc}{elisp}\n"
                             "(list (list 1 2) (list 3 4))\n\\end{lbsrc}\n"
                             "%#+RESULTS:\n\\begin{minted}{org}\n| 1 | 2 |\n| 3 | 4 |\n"
                             "\\end{minted}\n")))
      (should (= (length (latex-babel-map-src-blocks #'identity)) 1))
      (goto-char (point-max))
      (search-backward "| 3 | 4 |")
      (should-not (latex-babel-block-at-point)))))

(ert-deftest latex-babel-test-results-org-header ()
  "Any block with :results org gets a minted org block."
  (latex-babel-test-with-buffer
      "%#+header: :results org\n\\begin{lbsrc}{elisp}\n\"* Heading\"-!-\n\\end{lbsrc}\n"
    (latex-babel-execute-src-block)
    (should (string-match-p (regexp-quote "\\begin{minted}{org}\n* Heading\n\\end{minted}")
                            (buffer-string)))))

(ert-deftest latex-babel-test-org-results-environment-option ()
  "The environment for Org text can be changed."
  (let ((latex-babel-org-results-environment '("verbatim" . nil)))
    (should (equal (latex-babel-format-org ": 1\n")
                   "\\begin{verbatim}\n: 1\n\\end{verbatim}"))))

(ert-deftest latex-babel-test-org-results-weave ()
  "Weaving keeps minted org results that are exported."
  (latex-babel-test-with-buffer
      (concat "%#+header: :exports results\n\\begin{lbsrc}{elisp}\n1\n\\end{lbsrc}\n"
              "%#+RESULTS:\n\\begin{minted}{org}\n: 1\n\\end{minted}\n")
    (let ((out (latex-babel-weave-string)))
      (should (string-match-p (regexp-quote "\\begin{minted}{org}\n: 1\n\\end{minted}") out))
      (should-not (string-match-p "lbsrc" out)))))

(provide 'latex-babel-jupyter-test)
;;; latex-babel-jupyter-test.el ends here
