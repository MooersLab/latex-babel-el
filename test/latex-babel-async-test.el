;;; latex-babel-async-test.el --- ERT tests for :async blocks -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Tests for blocks with :async yes, which run in a child Emacs and
;; write their results when the child is done.

;;; Code:

(require 'ert)
(require 'latex-babel-test)

(defconst latex-babel-test--async-header
  "%#+header: :async yes\n\\begin{minted}{elisp}\n"
  "Start of an :async elisp block.")

(ert-deftest latex-babel-test-async-placeholder-then-result ()
  "An :async block writes a placeholder, then its result."
  (latex-babel-test-with-buffer
      (concat latex-babel-test--async-header "(+ 40 2)-!-\n\\end{minted}\n")
    (should-not (latex-babel-execute-src-block))
    (should (string-search latex-babel--async-placeholder (buffer-string)))
    (should (latex-babel-async-wait 60))
    (should-not (string-search latex-babel--async-placeholder (buffer-string)))
    (should (string-suffix-p "%#+RESULTS:\n\\begin{lbresults}\n42\n\\end{lbresults}\n"
                             (buffer-string)))))

(ert-deftest latex-babel-test-async-runs-in-child ()
  "The block runs in another process, not in this Emacs."
  (latex-babel-test-with-buffer
      (concat latex-babel-test--async-header "(emacs-pid)-!-\n\\end{minted}\n")
    (latex-babel-execute-src-block)
    (should (latex-babel-async-wait 60))
    (should (string-match "lbresults}\n\\([0-9]+\\)\n" (buffer-string)))
    (should-not (= (string-to-number (match-string 1 (buffer-string))) (emacs-pid)))))

(ert-deftest latex-babel-test-async-session-runs-sync ()
  "A block with a :session runs in this Emacs even with :async yes."
  (should-not (latex-babel--async-p
               (latex-babel-block--create :lang "python")
               '((:async . "yes") (:session . "main")))))

(ert-deftest latex-babel-test-async-force-sync ()
  "With `latex-babel--force-sync' the block runs at once."
  (latex-babel-test-with-buffer
      (concat latex-babel-test--async-header "(emacs-pid)-!-\n\\end{minted}\n")
    (let ((latex-babel--force-sync t))
      (should (equal (latex-babel-execute-src-block) (emacs-pid))))
    (should-not latex-babel--async-jobs)))

(ert-deftest latex-babel-test-async-append ()
  ":results append keeps the old results and adds the new ones."
  (latex-babel-test-with-buffer
      (concat "%#+header: :async yes :results append\n\\begin{minted}{elisp}\n"
              "(+ 1 1)-!-\n\\end{minted}\n"
              "%#+RESULTS:\n\\begin{lbresults}\nold\n\\end{lbresults}\n")
    (latex-babel-execute-src-block)
    (should-not (string-search latex-babel--async-placeholder (buffer-string)))
    (should (latex-babel-async-wait 60))
    (should (string-search "old\n2\n" (buffer-string)))))

(ert-deftest latex-babel-test-async-post ()
  ":post runs on the result that comes back from the child."
  (latex-babel-test-with-buffer
      (concat "%#+name: twice\n\\begin{minted}{elisp}\n(* 2 x)\n\\end{minted}\n"
              "%#+header: :async yes :post twice(x=*this*) :var x=5\n"
              "\\begin{minted}{elisp}\n(+ x 1)-!-\n\\end{minted}\n")
    (latex-babel-execute-src-block)
    (should (latex-babel-async-wait 60))
    (should (string-suffix-p "\\begin{lbresults}\n12\n\\end{lbresults}\n"
                             (buffer-string)))))

(ert-deftest latex-babel-test-async-error-removes-placeholder ()
  "An error in the child removes the placeholder and leaves no results."
  (latex-babel-test-with-buffer
      (concat latex-babel-test--async-header "(error \"boom\")-!-\n\\end{minted}\n")
    (latex-babel-execute-src-block)
    (should (latex-babel-async-wait 60))
    (should-not (string-search "RESULTS" (buffer-string)))))

(ert-deftest latex-babel-test-async-cancel ()
  "Cancelling stops the child and removes the placeholder."
  (latex-babel-test-with-buffer
      (concat latex-babel-test--async-header "(sleep-for 30)-!-\n\\end{minted}\n")
    (latex-babel-execute-src-block)
    (should (= (latex-babel-async-cancel) 1))
    (should-not latex-babel--async-jobs)
    (should-not (string-search "RESULTS" (buffer-string)))))

(ert-deftest latex-babel-test-async-edit-while-running ()
  "Text typed above the block while it runs does not lose the result."
  (latex-babel-test-with-buffer
      (concat latex-babel-test--async-header "(+ 1 2)-!-\n\\end{minted}\n")
    (latex-babel-execute-src-block)
    (goto-char (point-min))
    (insert "New text.\n")
    (should (latex-babel-async-wait 60))
    (should (string-prefix-p "New text.\n" (buffer-string)))
    (should (string-suffix-p "\\begin{lbresults}\n3\n\\end{lbresults}\n"
                             (buffer-string)))))

(ert-deftest latex-babel-test-async-weave-is-sync ()
  "Weaving runs :async blocks at once, so the woven file has the result."
  (latex-babel-test-with-buffer
      (concat "\\begin{document}\n%#+header: :async yes :exports both\n"
              "\\begin{minted}{elisp}\n(+ 2 3)\n\\end{minted}\n\\end{document}\n")
    (should (string-search "\\begin{lbresults}\n5\n\\end{lbresults}"
                           (latex-babel-weave-string t)))
    (should-not latex-babel--async-jobs)))

(ert-deftest latex-babel-test-regression-async-failure-keeps-results ()
  "A failed :async run leaves the block's earlier results in place.
A synchronous run that fails does not touch the old results, and an
:async run should behave the same.  Fixed in step 2 of the second
maintainability review."
  (latex-babel-test-with-buffer
      (concat latex-babel-test--async-header "(error \"boom\")-!-\n\\end{minted}\n"
              "%#+RESULTS:\n\\begin{lbresults}\nfrom an earlier run\n\\end{lbresults}\n")
    (latex-babel-execute-src-block)
    (should (latex-babel-async-wait 60))
    (should-not (string-search latex-babel--async-placeholder (buffer-string)))
    (should (string-search "\\begin{lbresults}\nfrom an earlier run\n\\end{lbresults}"
                           (buffer-string)))))

(ert-deftest latex-babel-test-regression-async-error-message ()
  "The message about a failed :async run holds only the child's error.
The stderr pipe's own status line, \"Process ... finished\", must not
end up in the message.  Fixed in step 2 of the second
maintainability review."
  (let ((messages nil))
    (cl-letf (((symbol-function 'message)
               (lambda (fmt &rest args)
                 (when fmt (push (apply #'format fmt args) messages)))))
      (latex-babel-test-with-buffer
          (concat latex-babel-test--async-header "(error \"boom\")-!-\n\\end{minted}\n")
        (latex-babel-execute-src-block)
        (should (latex-babel-async-wait 60))))
    (let ((failure (seq-find (lambda (m) (string-search "block failed" m)) messages)))
      (should failure)
      (should (string-search "boom" failure))
      (should-not (string-search "Process latex-babel-async" failure)))))

(ert-deftest latex-babel-test-async-cancel-restores-results ()
  "Cancelling a run puts the block's earlier results back."
  (latex-babel-test-with-buffer
      (concat latex-babel-test--async-header "(sleep-for 30)-!-\n\\end{minted}\n"
              "%#+RESULTS:\n\\begin{lbresults}\nfrom an earlier run\n\\end{lbresults}\n")
    (latex-babel-execute-src-block)
    (should (string-search latex-babel--async-placeholder (buffer-string)))
    (should (= (latex-babel-async-cancel) 1))
    (should-not (string-search latex-babel--async-placeholder (buffer-string)))
    (should (string-search "\\begin{lbresults}\nfrom an earlier run\n\\end{lbresults}"
                           (buffer-string)))))

(provide 'latex-babel-async-test)
;;; latex-babel-async-test.el ends here
