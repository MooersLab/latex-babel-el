;;; latex-babel-edit.el --- Edit a LaTeX source block in its language mode -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Blaine Mooers

;; Author: Blaine Mooers <blaine-mooers@ou.edu>
;; URL: https://github.com/MooersLab/latex-babel-el

;; This file is not part of GNU Emacs.
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; C-c ' on a source block opens its code in a separate buffer that uses
;; the language's own major mode (python-mode for Python, ess-r-mode for
;; R, and so on), so indentation, completion and highlighting work as
;; they do in a normal source file.  It is the same idea as Org's
;; `org-edit-special'.
;;
;; In the edit buffer:
;;
;;   C-c '    copy the code back into the document and close the buffer
;;   C-c C-k  close the buffer and throw the changes away
;;   C-x C-s  copy the code back and save the document, staying here
;;
;; Think of the edit buffer as a workbench next to the bookshelf: you
;; take one recipe card down, work on it with the right tools, and put
;; it back in the same slot.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'org-src)
(require 'latex-babel-parse)

(defcustom latex-babel-edit-window-setup 'other-window
  "Where the edit buffer appears.
`other-window' shows it in another window, `current-window' replaces
the document in the selected window."
  :type '(choice (const other-window) (const current-window))
  :group 'latex-babel)

(defvar-local latex-babel-edit--source nil
  "In an edit buffer, (BUFFER BEG END INDENT) for the block being edited.
BEG and END are markers around the body in the document, and INDENT
is the indentation that was removed from each body line.")

(defvar-local latex-babel-edit--active nil
  "In a document, the live edit buffers for its blocks.")

(defvar latex-babel-edit-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "C-c '") #'latex-babel-edit-exit)
    (define-key map (kbd "C-c C-k") #'latex-babel-edit-abort)
    (define-key map [remap save-buffer] #'latex-babel-edit-save)
    map)
  "Keymap for `latex-babel-edit-mode'.")

(define-minor-mode latex-babel-edit-mode
  "Minor mode in a buffer that edits one LaTeX source block.
\\<latex-babel-edit-mode-map>\\[latex-babel-edit-exit] copies the code back and closes the buffer.
\\[latex-babel-edit-abort] closes it without copying.
\\[latex-babel-edit-save] copies the code back and saves the document."
  :lighter " LBEdit"
  :keymap latex-babel-edit-mode-map
  :group 'latex-babel)

(defun latex-babel--common-indent (text)
  "Return the indentation shared by the start of each non-blank line of TEXT."
  (let ((indent nil))
    (dolist (line (split-string text "\n"))
      (unless (string-blank-p line)
        (string-match "\\`[ \t]*" line)
        (let ((this (match-string 0 line)))
          (setq indent (if (or (null indent) (< (length this) (length indent)))
                           this indent)))))
    (or indent "")))

(defun latex-babel--indent-lines (text indent)
  "Return TEXT with INDENT added to the start of each non-blank line."
  (mapconcat (lambda (l) (if (string-blank-p l) l (concat indent l)))
             (split-string text "\n") "\n"))

;;;###autoload
(defun latex-babel-edit-src-block ()
  "Edit the code of the source block at point in its language's mode."
  (interactive)
  (let* ((block (or (latex-babel-block-at-point)
                    (user-error "No source block at point")))
         (lang (latex-babel-block-lang block))
         (doc (current-buffer))
         (raw (buffer-substring-no-properties (latex-babel-block-body-begin block)
                                              (latex-babel-block-body-end block)))
         (indent (latex-babel--common-indent raw))
         (beg (copy-marker (latex-babel-block-body-begin block)))
         (end (copy-marker (latex-babel-block-body-end block) t))
         (offset (max 0 (- (point) (latex-babel-block-body-begin block))))
         (existing (cl-find-if (lambda (b)
                                 (and (buffer-live-p b)
                                      (with-current-buffer b
                                        (= (marker-position (nth 1 latex-babel-edit--source))
                                           (marker-position beg)))))
                               latex-babel-edit--active))
         (buf (or existing
                  (generate-new-buffer
                   (format "*latex-babel edit %s%s*"
                           (or lang "code")
                           (let ((n (latex-babel-block-name block)))
                             (if n (concat " " n) "")))))))
    (unless existing
      (with-current-buffer buf
        (insert (latex-babel-block-body block))
        (let ((mode (and lang (org-src-get-lang-mode lang))))
          (if (and mode (fboundp mode))
              (condition-case err
                  (funcall mode)
                (error (message "latex-babel: %s failed (%s); using fundamental-mode"
                                mode (error-message-string err))
                       (fundamental-mode)))
            (fundamental-mode)))
        (setq latex-babel-edit--source (list doc beg end indent))
        (latex-babel-edit-mode 1)
        (set-buffer-modified-p nil)
        (setq header-line-format
              (substitute-command-keys
               "Edit, then \\[latex-babel-edit-exit] to finish or \\[latex-babel-edit-abort] to abort"))
        ;; Put point where it was in the document, if it was in the body.
        (goto-char (min (point-max) (1+ (max 0 (- offset (length indent)))))))
      (push buf latex-babel-edit--active))
    (if (eq latex-babel-edit-window-setup 'current-window)
        (switch-to-buffer buf)
      (pop-to-buffer buf))
    buf))

(defun latex-babel-edit--write-back ()
  "Copy the edit buffer's text back into the document."
  (pcase-let ((`(,doc ,beg ,end ,indent) latex-babel-edit--source))
    (unless (buffer-live-p doc)
      (user-error "The document buffer is gone"))
    (let ((text (string-remove-suffix "\n" (buffer-substring-no-properties
                                           (point-min) (point-max)))))
      (with-current-buffer doc
        (save-excursion
          (let ((new (if (string-empty-p text)
                         ""
                       (concat (latex-babel--indent-lines text indent) "\n"))))
            (unless (equal new (buffer-substring-no-properties beg end))
              (goto-char beg)
              (delete-region beg end)
              (insert new)
              (set-marker end (point)))))))
    (set-buffer-modified-p nil)))

(defun latex-babel-edit--close ()
  "Kill the edit buffer and return to the document."
  (pcase-let ((`(,doc ,beg ,_end ,_indent) latex-babel-edit--source)
              (buf (current-buffer)))
    (when (buffer-live-p doc)
      (with-current-buffer doc
        (setq latex-babel-edit--active (delq buf latex-babel-edit--active))))
    (let ((win (get-buffer-window buf)))
      (if (and win (not (one-window-p t)) (eq latex-babel-edit-window-setup 'other-window))
          (delete-window win)
        (when (buffer-live-p doc) (switch-to-buffer doc))))
    (kill-buffer buf)
    (when (buffer-live-p doc)
      (let ((win (get-buffer-window doc)))
        (when win
          (select-window win)
          (goto-char beg))))))

(defun latex-babel-edit-exit ()
  "Copy the code back into the document and close the edit buffer."
  (interactive)
  (latex-babel-edit--write-back)
  (latex-babel-edit--close))

(defun latex-babel-edit-abort ()
  "Close the edit buffer without copying the code back."
  (interactive)
  (latex-babel-edit--close))

(defun latex-babel-edit-save ()
  "Copy the code back into the document and save the document."
  (interactive)
  (latex-babel-edit--write-back)
  (let ((doc (car latex-babel-edit--source)))
    (with-current-buffer doc
      (if buffer-file-name
          (save-buffer)
        (message "latex-babel: the document has no file; code copied back only")))))

(provide 'latex-babel-edit)
;;; latex-babel-edit.el ends here
