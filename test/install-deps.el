;;; install-deps.el --- Install optional test tools into .deps -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Run by "make deps".  Installs package-lint, polymode and ESS from
;; MELPA into the folder .deps of the repository.  When the environment
;; variable LB_ORG_FROM_ELPA is set, it also installs the newest Org
;; from GNU ELPA, so CI can test against it as well as the built-in Org.

;;; Code:

(require 'package)

(setq package-user-dir (expand-file-name ".deps"))
(setq package-archives '(("gnu" . "https://elpa.gnu.org/packages/")
                         ("melpa" . "https://melpa.org/packages/")))
(package-initialize)
(package-refresh-contents)

(dolist (pkg '(package-lint polymode ess))
  (unless (package-installed-p pkg)
    (package-install pkg)))

(when (getenv "LB_ORG_FROM_ELPA")
  (let ((org (cadr (assq 'org package-archive-contents))))
    (when org
      (package-install org))))

;;; install-deps.el ends here
