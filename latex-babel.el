;;; latex-babel.el --- Org-babel style literate programming in LaTeX buffers -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Blaine Mooers

;; Author: Blaine Mooers <blaine-mooers@ou.edu>
;; Version: 0.12.0
;; Package-Requires: ((emacs "29.1") (org "9.6"))
;; Keywords: tex, tools, languages
;; URL: https://github.com/MooersLab/latex-babel-el

;; This file is not part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; latex-babel brings org-babel style source block evaluation to LaTeX
;; buffers.  A source block is an ordinary minted, lstlisting, Verbatim
;; or lbsrc environment.  Header arguments live in LaTeX comments that
;; start with %#+ so that the document still compiles without Emacs:
;;
;;   %#+name: mean
;;   %#+header: :results output
;;   \begin{minted}{python}
;;   print(sum([1, 2, 3]) / 3)
;;   \end{minted}
;;
;; Turn on `latex-babel-mode' and press C-c C-c inside the block.  The
;; result appears below the block:
;;
;;   %#+RESULTS: mean
;;   \begin{lbresults}
;;   2.0
;;   \end{lbresults}
;;
;; The package does not implement any language itself.  It calls the
;; language backends that ship with Org (ob-python, ob-R, ob-shell and
;; the rest), so every language that org-babel supports works here.
;;
;; Jupyter kernels work through emacs-jupyter: give the block a header
;; such as :lang jupyter-python :session py.  Such blocks run in a
;; hidden Org buffer, and their Org text results are written into a
;; \begin{minted}{org} block.
;;
;; A block with :async yes runs in a second Emacs, so you can keep
;; writing while it works; C-c , K stops it.  Blocks with a :session
;; run in this Emacs.
;;
;; The full manual is in Info: C-h i m latex-babel RET.  Its source,
;; doc/latex-babel.texi, is made from README.md.

;;; Code:

(require 'latex-babel-project)
(require 'latex-babel-parse)
(require 'latex-babel-results)
(require 'latex-babel-ref)
(require 'latex-babel-cache)
(require 'latex-babel-noweb)
(require 'latex-babel-exec)
(require 'latex-babel-session)
(require 'latex-babel-tangle)
(require 'latex-babel-weave)
(require 'latex-babel-inline)
(require 'latex-babel-call)
(require 'latex-babel-lob)
(require 'latex-babel-tools)
(require 'latex-babel-edit)

(defvar latex-babel-command-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "e") #'latex-babel-execute-src-block)
    (define-key map (kbd "C-e") #'latex-babel-execute-src-block)
    (define-key map (kbd "n") #'latex-babel-next-src-block)
    (define-key map (kbd "p") #'latex-babel-previous-src-block)
    (define-key map (kbd "k") #'latex-babel-remove-result)
    (define-key map (kbd "b") #'latex-babel-execute-buffer)
    (define-key map (kbd "z") #'latex-babel-switch-to-session)
    (define-key map (kbd "l") #'latex-babel-load-in-session)
    (define-key map (kbd "c") #'latex-babel-clear-cache)
    (define-key map (kbd "t") #'latex-babel-tangle)
    (define-key map (kbd "w") #'latex-babel-weave)
    (define-key map (kbd "i") #'latex-babel-execute-inline-buffer)
    (define-key map (kbd "B") #'latex-babel-execute-project)
    (define-key map (kbd "T") #'latex-babel-tangle-project)
    (define-key map (kbd "f") #'latex-babel-find-master-file)
    (define-key map (kbd "m") #'latex-babel-compile)
    (define-key map (kbd "v") #'latex-babel-expand-src-block)
    (define-key map (kbd "s") #'latex-babel-execute-section)
    (define-key map (kbd "g") #'latex-babel-goto-named-src-block)
    (define-key map (kbd "h") #'latex-babel-mark-block)
    (define-key map (kbd "d") #'latex-babel-demarcate-block)
    (define-key map (kbd "I") #'latex-babel-view-src-block-info)
    (define-key map (kbd "C") #'latex-babel-check-src-block)
    (define-key map (kbd "j") #'latex-babel-insert-header-arg)
    (define-key map (kbd "<") #'latex-babel-insert-src-block)
    (define-key map (kbd "K") #'latex-babel-async-cancel)
    map)
  "Keymap of latex-babel commands, bound to a prefix key in `latex-babel-mode-map'.")

(defvar latex-babel-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "C-c C-c") #'latex-babel-ctrl-c-ctrl-c)
    (define-key map (kbd "C-c '") #'latex-babel-edit-special)
    (define-key map (kbd "C-c ,") latex-babel-command-map)
    map)
  "Keymap for `latex-babel-mode'.")

;;;###autoload
(define-minor-mode latex-babel-mode
  "Evaluate org-babel style source blocks in a LaTeX buffer.

\\<latex-babel-mode-map>Inside a source block, \\[latex-babel-ctrl-c-ctrl-c] runs the block
and inserts its results below it.  Outside a source block, the key
runs whatever command it had before this mode was turned on, for
example `TeX-command-master' in AUCTeX.

\\{latex-babel-mode-map}"
  :lighter " LBabel"
  :keymap latex-babel-mode-map
  :group 'latex-babel
  (if latex-babel-mode
      (add-hook 'completion-at-point-functions #'latex-babel-completion-at-point nil t)
    (remove-hook 'completion-at-point-functions #'latex-babel-completion-at-point t)))

(defun latex-babel-ctrl-c-ctrl-c (&optional arg)
  "Run the source block, CALL line or inline call at point.
Elsewhere, fall back to the usual command.
Inside a block, a prefix ARG runs the block even when its cached
results are up to date.  Outside a block, ARG is passed on to the
fallback command as its prefix argument."
  (interactive "P")
  (cond
   ((latex-babel-inline-at-point)
    (latex-babel-execute-inline))
   ((latex-babel-call-at-point)
    (latex-babel-execute-call-line))
   ((latex-babel-block-at-point)
    (latex-babel-execute-src-block nil arg))
   (t
    (let ((cmd (let ((latex-babel-mode nil))
                 (key-binding (kbd "C-c C-c")))))
      (if (commandp cmd)
          (let ((current-prefix-arg arg))
            (call-interactively cmd))
        (user-error "No source block at point"))))))

(defun latex-babel-edit-special (&optional arg)
  "Edit the source block at point, or fall back to the usual command.
ARG is passed on to the fallback command as its prefix argument."
  (interactive "P")
  (if (latex-babel-block-at-point)
      (latex-babel-edit-src-block)
    (let ((cmd (let ((latex-babel-mode nil))
                 (key-binding (kbd "C-c '")))))
      (if (commandp cmd)
          (let ((current-prefix-arg arg))
            (call-interactively cmd))
        (user-error "No source block at point")))))

(defun latex-babel-expand-src-block ()
  "Show the body of the block at point with noweb references expanded.
The expanded code appears in a separate buffer in the block's language
mode, as with `org-babel-expand-src-block'."
  (interactive)
  (latex-babel-with-lookup-cache
   (let* ((block (latex-babel-block-at-point-or-error))
          (lang (latex-babel-block-lang block))
          (params (latex-babel-process-params block))
          (body (latex-babel-block-expanded-body block params :eval))
          (buf (get-buffer-create "*latex-babel expanded*")))
     (with-current-buffer buf
       (let ((inhibit-read-only t))
         (erase-buffer)
         (insert body)
         (let ((mode (and lang (org-src-get-lang-mode lang))))
           (when (fboundp mode) (delay-mode-hooks (funcall mode))))
         (goto-char (point-min))))
     (pop-to-buffer buf))))

(provide 'latex-babel)
;;; latex-babel.el ends here
