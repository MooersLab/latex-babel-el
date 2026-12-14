;;; latex-babel-session-cache-test.el --- ERT tests for sessions and caching -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Phase 3 tests.  Caching is tested with Emacs Lisp blocks that count
;; how often they run.  Sessions are tested with Python, shell and R;
;; each of those tests is skipped when its interpreter is missing.  The
;; R tests also need ESS.

;;; Code:

(require 'ert)
(require 'latex-babel-test)

;; Debian and Homebrew install ESS outside the normal load path.
;; The Makefile adds the ESS folder with -L.  These globs are fallbacks
;; for running the tests some other way.
(unless (locate-library "ess-r-mode")
  (dolist (dir (append (file-expand-wildcards "~/minimal-emacs.d/var/elpa/ess-*")
                       (file-expand-wildcards "~/.minimal-emacs.d/var/elpa/ess-*")
                       (file-expand-wildcards "~/.emacs.d/elpa/ess-*")
                       (file-expand-wildcards "~/.emacs.d/var/elpa/ess-*")
                       (file-expand-wildcards "~/.emacs.d/straight/build/ess")
                       (file-expand-wildcards "~/.emacs.d/elpaca/builds/ess")
                       (file-expand-wildcards "/usr/share/emacs/site-lisp/elpa/ess-*")))
    (when (file-directory-p dir)
      (add-to-list 'load-path dir)
      (add-to-list 'load-path (expand-file-name "lisp" dir)))))

(defvar ess-ask-for-ess-directory)
(defvar ess-history-file)
(defvar inferior-R-args)

(defvar latex-babel-test--runs 0
  "How many times a test block has run.")

(defun latex-babel-test--kill-session (name)
  "Kill the session buffer called NAME without asking."
  (let ((buf (get-buffer name)))
    (when buf
      (let ((kill-buffer-query-functions nil))
        (when (get-buffer-process buf)
          (set-process-query-on-exit-flag (get-buffer-process buf) nil))
        (kill-buffer buf)))))

(defun latex-babel-test--elc-emacs-version (library)
  "Return the Emacs version that byte-compiled LIBRARY, or nil.
The version is read from the header of the .elc file."
  (let ((elc (locate-library (concat library ".elc") t)))
    (when elc
      (with-temp-buffer
        (insert-file-contents elc nil 0 400)
        (when (re-search-forward "^;;; in Emacs version \\([0-9.]+\\)" nil t)
          (match-string 1))))))

(defun latex-babel-test--use-ess-source ()
  "Put a copy of ESS without .elc files at the front of `load-path'.
This is needed when the ESS .elc files were compiled by a different
Emacs, for example a development build that shares the same package
folder, because .elc files are not portable between Emacs versions."
  (let* ((dir (file-name-directory (locate-library "ess-r-mode")))
         (copy (make-temp-file "latex-babel-ess-" t)))
    (copy-directory dir copy t t t)
    ;; A Git checkout keeps the R support files in ../etc; a package
    ;; from MELPA keeps them in etc inside the package folder.
    (let ((etc (expand-file-name "../etc" dir)))
      (when (and (not (file-directory-p (expand-file-name "etc" copy)))
                 (file-directory-p etc))
        (copy-directory etc (expand-file-name "etc" copy) t t t)))
    (dolist (elc (directory-files-recursively copy "\\.elc\\'"))
      (delete-file elc))
    (push copy load-path)
    copy))

(defun latex-babel-test--require-r ()
  "Load ESS and ob-R, or skip the current test with the reason."
  (unless (executable-find "R")
    (ert-skip "R is not on the PATH that Emacs sees"))
  (unless (locate-library "ess-r-mode")
    (ert-skip "ESS not found; run make where-ess, or make test ESS_DIR=/path/to/ess"))
  (unless (featurep 'ess-r-mode)
    (let ((compiled-by (latex-babel-test--elc-emacs-version "ess-custom")))
      (when (and compiled-by (not (equal compiled-by emacs-version)))
        (message "ESS was compiled by Emacs %s, not %s; loading its .el files from %s"
                 compiled-by emacs-version (latex-babel-test--use-ess-source)))))
  (require 'ob-R)
  (require 'ess-r-mode))

(defun latex-babel-test--execute-nth (n &optional force)
  "Run the Nth source block of the buffer, counting from 1.
FORCE is passed on to `latex-babel-execute-src-block'."
  (goto-char (point-min))
  (latex-babel-next-src-block n)
  (forward-line 1)
  (latex-babel-execute-src-block nil force))

;;; Caching

(ert-deftest latex-babel-test-cache-skips-rerun ()
  "A cached block runs once, then returns its stored results."
  (setq latex-babel-test--runs 0)
  (latex-babel-test-with-buffer
      "%#+header: :cache yes\n\\begin{minted}{elisp}\n(progn (setq latex-babel-test--runs (1+ latex-babel-test--runs)) 42)\n\\end{minted}\n"
    (should (equal (latex-babel-test--execute-nth 1) 42))
    (should (string-match-p "^%#\\+RESULTS\\[[0-9a-f]\\{40\\}\\]:$" (buffer-string)))
    (should (equal (latex-babel-test--execute-nth 1) 42))
    (should (= latex-babel-test--runs 1))))

(ert-deftest latex-babel-test-cache-force ()
  "FORCE runs a cached block again."
  (setq latex-babel-test--runs 0)
  (latex-babel-test-with-buffer
      "%#+header: :cache yes\n\\begin{minted}{elisp}\n(setq latex-babel-test--runs (1+ latex-babel-test--runs))\n\\end{minted}\n"
    (latex-babel-test--execute-nth 1)
    (latex-babel-test--execute-nth 1 t)
    (should (= latex-babel-test--runs 2))
    (should (= 1 (how-many "RESULTS" (point-min) (point-max))))))

(ert-deftest latex-babel-test-cache-body-change ()
  "Changing the code makes the cache miss."
  (latex-babel-test-with-buffer
      "%#+header: :cache yes\n\\begin{minted}{elisp}\n(+ 1 1)\n\\end{minted}\n"
    (latex-babel-test--execute-nth 1)
    (let ((old (latex-babel-stored-hash (progn (goto-char (point-min))
                                               (forward-line 2)
                                               (latex-babel-block-at-point)))))
      (goto-char (point-min))
      (search-forward "(+ 1 1)")
      (replace-match "(+ 2 2)")
      (should (equal (latex-babel-test--execute-nth 1) 4))
      (should-not (equal old (latex-babel-stored-hash (latex-babel-block-at-point))))
      (should (string-match-p "lbresults}\n4\n" (buffer-string))))))

(ert-deftest latex-babel-test-cache-var-change ()
  "Changing an input table makes a cached block run again."
  (setq latex-babel-test--runs 0)
  (latex-babel-test-with-buffer
      "%#+name: data\n\\begin{tabular}{rr}\n1 & 2 \\\\\n\\end{tabular}\n\n%#+header: :var d=data :cache yes\n\\begin{minted}{elisp}\n(progn (setq latex-babel-test--runs (1+ latex-babel-test--runs)) (apply #'+ (car d)))\n\\end{minted}\n"
    (should (equal (latex-babel-test--execute-nth 1) 3))
    (should (equal (latex-babel-test--execute-nth 1) 3))
    (should (= latex-babel-test--runs 1))
    (goto-char (point-min))
    (search-forward "1 & 2")
    (replace-match "5 & 2")
    (should (equal (latex-babel-test--execute-nth 1) 7))
    (should (= latex-babel-test--runs 2))))

(ert-deftest latex-babel-test-cache-hit-for-var-reference ()
  "A :var reference to a cached block reads its stored table."
  (setq latex-babel-test--runs 0)
  (latex-babel-test-with-buffer
      "%#+name: src\n%#+header: :cache yes\n\\begin{minted}{elisp}\n(progn (setq latex-babel-test--runs (1+ latex-babel-test--runs)) '((1 2) (3 4)))\n\\end{minted}\n\n%#+header: :var tb=src\n\\begin{minted}{elisp}\n(caadr tb)\n\\end{minted}\n"
    (latex-babel-test--execute-nth 1)
    (should (equal (latex-babel-test--execute-nth 2) 3))
    (should (= latex-babel-test--runs 1))))

(ert-deftest latex-babel-test-read-stored-results ()
  "Stored results of each kind read back as Lisp values."
  (latex-babel-test-with-buffer
      "\\begin{minted}{elisp}\nx\n\\end{minted}\n%#+RESULTS:\n\\begin{itemize}\n\\item a\n\\item b\n\\end{itemize}\n"
    (forward-line 1)
    (should (equal (latex-babel-stored-result (latex-babel-block-at-point)) '("a" "b"))))
  (latex-babel-test-with-buffer
      "\\begin{minted}{elisp}\nx\n\\end{minted}\n%#+RESULTS:\n\\includegraphics[width=3cm]{fig.png}\n"
    (forward-line 1)
    (should (equal (latex-babel-stored-result (latex-babel-block-at-point)) "fig.png")))
  (latex-babel-test-with-buffer
      "\\begin{minted}{elisp}\nx\n\\end{minted}\n%#+RESULTS:\n%#+begin_raw_results\n\\textbf{b}\n%#+end_raw_results\n"
    (forward-line 1)
    (should (equal (latex-babel-stored-result (latex-babel-block-at-point)) "\\textbf{b}"))))

(ert-deftest latex-babel-test-clear-cache ()
  "Clearing the cache removes the hash from every results line."
  (latex-babel-test-with-buffer
      "%#+header: :cache yes\n\\begin{minted}{elisp}\n1\n\\end{minted}\n"
    (latex-babel-test--execute-nth 1)
    (latex-babel-clear-cache)
    (should (string-match-p "^%#\\+RESULTS:$" (buffer-string)))))

;;; Sessions

(ert-deftest latex-babel-test-shell-session ()
  "Two shell blocks share a variable through :session."
  (unwind-protect
      (latex-babel-test-with-buffer
          "%#+PROPERTY: header-args:bash :session *lbsh* :results output\n\\begin{minted}{bash}\nGREETING=hello\n\\end{minted}\n\n\\begin{minted}{bash}\necho \"$GREETING world\"\n\\end{minted}\n"
        (latex-babel-test--execute-nth 1)
        (latex-babel-test--execute-nth 2)
        (should (string-match-p "lbresults}\nhello world\n" (buffer-string))))
    (latex-babel-test--kill-session "*lbsh*")))

(ert-deftest latex-babel-test-python-session-value ()
  "A Python session returns the last expression as a value."
  (skip-unless (latex-babel-test--python-p))
  (require 'ob-python)
  (unwind-protect
      (latex-babel-test-with-buffer
          "%#+PROPERTY: header-args:python :session lbpy2\n\\begin{minted}{python}\nimport math\nr = 2\n\\end{minted}\n\n\\begin{minted}{python}\nround(math.pi * r ** 2, 3)\n\\end{minted}\n"
        (latex-babel-test--execute-nth 1)
        (should (equal (latex-babel-test--execute-nth 2) 12.566)))
    (latex-babel-test--kill-session "*lbpy2*")))

(ert-deftest latex-babel-test-switch-to-session ()
  "The switch command starts the session and shows its buffer."
  (skip-unless (latex-babel-test--python-p))
  (require 'ob-python)
  (unwind-protect
      (latex-babel-test-with-buffer
          "%#+header: :session lbpy3\n\\begin{minted}{python}\nx = 1-!-\n\\end{minted}\n"
        (save-window-excursion
          (latex-babel-switch-to-session)
          (should (equal (buffer-name) "*lbpy3*"))
          (should (get-buffer-process (current-buffer)))))
    (latex-babel-test--kill-session "*lbpy3*")))

(ert-deftest latex-babel-test-switch-to-shell-session ()
  "A bash block finds ob-shell's session function."
  (unwind-protect
      (latex-babel-test-with-buffer
          "%#+header: :session *lbsh2*\n\\begin{minted}{bash}\necho hi-!-\n\\end{minted}\n"
        (save-window-excursion
          (latex-babel-switch-to-session)
          (should (equal (buffer-name) "*lbsh2*"))))
    (latex-babel-test--kill-session "*lbsh2*")))

(ert-deftest latex-babel-test-session-required ()
  "Session commands refuse a block without :session."
  (latex-babel-test-with-buffer
      "\\begin{minted}{python}\nx = 1-!-\n\\end{minted}\n"
    (should-error (latex-babel-switch-to-session) :type 'user-error)))

(ert-deftest latex-babel-test-r-session ()
  "Two R blocks share state through an ESS session."
  (latex-babel-test--require-r)
  (let ((ess-ask-for-ess-directory nil)
        (ess-history-file nil)
        (inferior-R-args "--no-save --no-restore"))
    (unwind-protect
        (latex-babel-test-with-buffer
            "%#+PROPERTY: header-args:R :session *lbR*\n\\begin{minted}{r}\nv <- c(3, 4)\n\\end{minted}\n\n\\begin{minted}{r}\nsqrt(sum(v^2))\n\\end{minted}\n"
          (latex-babel-test--execute-nth 1)
          (should (equal (latex-babel-test--execute-nth 2) 5)))
      (latex-babel-test--kill-session "*lbR*"))))

(ert-deftest latex-babel-test-r-table ()
  "An R data frame comes back as a booktabs tabular with a header."
  (latex-babel-test--require-r)
  (let ((ess-ask-for-ess-directory nil))
    (latex-babel-test-with-buffer
        "%#+header: :colnames yes\n\\begin{minted}{r}\ndata.frame(x = 1:2, y = c(10, 20))-!-\n\\end{minted}\n"
      (latex-babel-execute-src-block)
      (should (string-match-p "x & y \\\\\\\\\n\\\\midrule\n1 & 10 \\\\\\\\\n2 & 20 \\\\\\\\"
                              (buffer-string))))))

(provide 'latex-babel-session-cache-test)
;;; latex-babel-session-cache-test.el ends here
