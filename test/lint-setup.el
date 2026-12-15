;;; lint-setup.el --- Prepare package-lint for "make lint" -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Loaded by "make lint".  Points package.el at the package lists that
;; "make deps" downloaded into .deps, so package-lint can check that
;; every dependency in Package-Requires is installable.

;;; Code:

(require 'package)
(require 'package-lint)

(setq package-user-dir (expand-file-name ".deps"))
(setq package-archives '(("gnu" . "https://elpa.gnu.org/packages/")
                         ("melpa" . "https://melpa.org/packages/")))
(package-initialize)
;; Without the package lists, package-lint reports every dependency,
;; even Org, as "not installable".  "make deps" downloads the lists, but
;; "make lint" also works on a machine that already has package-lint
;; installed elsewhere, so fetch the lists here when they are missing.
(unless package-archive-contents
  (package-refresh-contents))
(setq package-lint-main-file "latex-babel.el")

;;; lint-setup.el ends here
