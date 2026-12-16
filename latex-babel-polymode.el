;;; latex-babel-polymode.el --- Optional polymode support for latex-babel -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Blaine Mooers

;; Author: Blaine Mooers <blaine-mooers@ou.edu>
;; URL: https://github.com/MooersLab/latex-babel-el

;; This file is not part of GNU Emacs.
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; With polymode installed, `poly-latex-babel-mode' shows each source
;; block in its own language mode inside the LaTeX buffer: Python code
;; is highlighted and indented as Python, R code as R, and the prose
;; around it stays in LaTeX mode.  This is optional; latex-babel works
;; without it, and C-c ' gives the same tools in a separate buffer.
;;
;; To use it:
;;
;;   (require 'latex-babel-polymode)
;;   (add-hook 'poly-latex-babel-mode-hook #'latex-babel-mode)
;;
;; then M-x poly-latex-babel-mode in a document, or add
;;
;;   (add-to-list 'auto-mode-alist '("\\.tex\\'" . poly-latex-babel-mode))
;;
;; to use it for every .tex file.

;;; Code:

(require 'polymode)
(require 'latex-babel)

(defcustom latex-babel-polymode-host-mode
  (if (fboundp 'LaTeX-mode) 'LaTeX-mode 'latex-mode)
  "Major mode for the LaTeX text around the source blocks."
  :type 'symbol
  :group 'latex-babel)

(define-hostmode poly-latex-babel-hostmode
  :mode latex-babel-polymode-host-mode)

(define-auto-innermode poly-latex-babel-minted-innermode
  :head-matcher "^[ \t]*\\\\begin{\\(?:minted\\|lbsrc\\)}\\(?:\\[[^]\n]*\\]\\)?{[^}\n]+}[^\n]*\n"
  :tail-matcher "^[ \t]*\\\\end{\\(?:minted\\|lbsrc\\)}"
  :mode-matcher (cons "\\\\begin{\\(?:minted\\|lbsrc\\)}\\(?:\\[[^]\n]*\\]\\)?{\\([^}\n]+\\)}" 1)
  :head-mode 'host
  :tail-mode 'host)

(define-auto-innermode poly-latex-babel-lstlisting-innermode
  :head-matcher "^[ \t]*\\\\begin{lstlisting}\\[[^]\n]*language=[^]\n]*\\][^\n]*\n"
  :tail-matcher "^[ \t]*\\\\end{lstlisting}"
  :mode-matcher (cons "\\\\begin{lstlisting}\\[[^]\n]*language=\\([^],\n]+\\)" 1)
  :head-mode 'host
  :tail-mode 'host)

;;;###autoload (autoload 'poly-latex-babel-mode "latex-babel-polymode" nil t)
;; `define-polymode' expands into a call to `easy-mmode-define-keymap',
;; which Emacs 29.1 made obsolete.  From Emacs 30 on, that warning
;; stops "make compile", which treats warnings as errors.  The call is
;; inside polymode, not in this file, so only the warning is silenced.
(with-suppressed-warnings ((obsolete easy-mmode-define-keymap))
  (define-polymode poly-latex-babel-mode
    :hostmode 'poly-latex-babel-hostmode
    :innermodes '(poly-latex-babel-minted-innermode
                  poly-latex-babel-lstlisting-innermode)))

(provide 'latex-babel-polymode)
;;; latex-babel-polymode.el ends here
