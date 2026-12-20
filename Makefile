EMACS ?= emacs
# ESS is needed only by the R tests.  The Makefile looks for it in the
# usual package folders, including minimal-emacs.d (var/elpa),
# package.el, straight, elpaca, Doom and Homebrew.
# Override with: make test ESS_DIR=/path/to/folder/with/ess-r-mode.el
ESS_ROOTS = $(CURDIR)/.deps $(HOME)/minimal-emacs.d/var/elpa $(HOME)/.minimal-emacs.d/var/elpa \
	$(HOME)/.emacs.d $(HOME)/.config/emacs $(wildcard $(HOME)/.emacs.default*) \
	/opt/homebrew/share/emacs/site-lisp /usr/local/share/emacs/site-lisp \
	/usr/share/emacs/site-lisp
ESS_DIR ?= $(shell for d in $(ESS_ROOTS); do [ -d "$$d" ] && find "$$d/" -name ess-r-mode.el -not -path '*/.git/*' 2>/dev/null; done | head -n 1 | xargs dirname 2>/dev/null)

# AUCTeX is needed only by the AUCTeX test and is found the same way.
# Override with: make test AUCTEX_DIR=/path/to/folder/with/tex.el
AUCTEX_DIR ?= $(shell for d in $(ESS_ROOTS) /usr/share/emacs/site-lisp/auctex; do [ -d "$$d" ] && find "$$d/" -name tex.el -path '*auctex*' -not -path '*/.git/*' 2>/dev/null; done | head -n 1 | xargs dirname 2>/dev/null)

# polymode is needed only by latex-babel-polymode.el and its test.
# Override with: make test POLYMODE_DIR=/path/to/folder/with/polymode.el
POLYMODE_DIR ?= $(shell for d in $(ESS_ROOTS); do [ -d "$$d" ] && find "$$d/" -name polymode.el -not -path '*/.git/*' 2>/dev/null; done | head -n 1 | xargs dirname 2>/dev/null)

# package-lint is needed only by "make lint".  "make deps" installs it.
PACKAGE_LINT_DIR ?= $(shell for d in $(ESS_ROOTS); do [ -d "$$d" ] && find "$$d/" -name package-lint.el -not -path '*/.git/*' 2>/dev/null; done | head -n 1 | xargs dirname 2>/dev/null)

# Set ORG_DIR to test against an Org that is newer than the built-in one,
# for example: make test ORG_DIR=$$(ls -d .deps/org-[0-9]*)
ORG_DIR ?=

BATCH = $(EMACS) -Q --batch $(if $(ORG_DIR),-L $(ORG_DIR)) -L . -L test $(if $(ESS_DIR),-L $(ESS_DIR)) \
	$(if $(AUCTEX_DIR),-L $(AUCTEX_DIR) -L $(AUCTEX_DIR)/..) \
	$(if $(POLYMODE_DIR),-L $(POLYMODE_DIR))

TESTS = test/latex-babel-test.el test/latex-babel-results-test.el test/latex-babel-ref-test.el test/latex-babel-session-cache-test.el test/latex-babel-noweb-tangle-test.el test/latex-babel-weave-test.el test/latex-babel-edit-inline-test.el test/latex-babel-project-test.el test/latex-babel-jupyter-test.el test/latex-babel-call-test.el test/latex-babel-lob-test.el test/latex-babel-tools-test.el test/latex-babel-async-test.el test/latex-babel-helpers-test.el

ELS = latex-babel-project.el latex-babel-async.el latex-babel-parse.el latex-babel-results.el latex-babel-ref.el latex-babel-cache.el latex-babel-noweb.el latex-babel-exec.el latex-babel-session.el latex-babel-tangle.el latex-babel-inline.el latex-babel-call.el latex-babel-lob.el latex-babel-tools.el latex-babel-edit.el latex-babel-weave.el latex-babel.el
# The polymode file is compiled and checked only when polymode is found.
ELS += $(if $(POLYMODE_DIR),latex-babel-polymode.el)

.PHONY: all test test-r compile checkdoc lint spell deps clean where-ess texi info

all: compile test

test:
	$(BATCH) $(foreach t,$(TESTS),-l $(t)) -f ert-run-tests-batch-and-exit

# Run only the R tests and show the full error of each failure.
test-r:
	$(BATCH) $(foreach t,$(TESTS),-l $(t)) --eval '(setq ert-batch-backtrace-right-margin 200)' --eval '(ert-run-tests-batch-and-exit "latex-babel-test-r-")'

compile: clean
	$(BATCH) --eval '(setq byte-compile-error-on-warn t)' -f batch-byte-compile $(ELS)

# Fails when checkdoc prints any warning, so CI notices.
checkdoc:
	$(BATCH) --eval '(dolist (f (list $(foreach f,$(ELS),"$(f)"))) (checkdoc-file f))' 2>&1 | tee .checkdoc.log
	@! grep -q "^Warning" .checkdoc.log

# package-lint checks the MELPA rules: headers, prefixes, dependencies.
# It reads the package lists that "make deps" downloads into .deps.
# The polymode file is left out because MELPA does not ship it.
lint:
	@test -n "$(PACKAGE_LINT_DIR)" || { echo "package-lint not found; run make deps"; exit 1; }
	$(BATCH) -L $(PACKAGE_LINT_DIR) -l test/lint-setup.el \
	  -f package-lint-batch-and-exit $(filter-out latex-babel-polymode.el,$(ELS))

# Spell check of the code, tests and documentation with codespell
# (pip install codespell).  Words that are misspelled on purpose, such
# as the typos that the header-argument check must catch, are listed
# in .codespellrc.
spell:
	codespell *.el test/*.el README.md CHANGELOG.md latex-babel.sty examples/demo.tex

# Install the optional test tools into .deps with package.el:
# package-lint, polymode and ESS from MELPA, and, when LB_ORG_FROM_ELPA
# is set, the newest Org from GNU ELPA.  CI uses this; on your own
# machine the Makefile finds the packages you already have.
deps:
	$(EMACS) -Q --batch -l test/install-deps.el

# The Info manual.  "make texi" remakes doc/latex-babel.texi from
# README.md (needs pandoc); "make info" builds doc/latex-babel.info from
# it (needs makeinfo, from Texinfo).
texi:
	sh doc/readme-to-texi.sh

info: doc/latex-babel.info

doc/latex-babel.info: doc/latex-babel.texi
	makeinfo --no-split $< -o $@

clean:
	rm -f *.elc test/*.elc

where-ess:
	@echo "ESS_DIR = $(if $(ESS_DIR),$(ESS_DIR),not found)"
	@echo "R       = $$(command -v R || echo not found)"
	@echo "AUCTEX_DIR = $(if $(AUCTEX_DIR),$(AUCTEX_DIR),not found)"
	@echo "POLYMODE_DIR = $(if $(POLYMODE_DIR),$(POLYMODE_DIR),not found)"
	@echo "PACKAGE_LINT_DIR = $(if $(PACKAGE_LINT_DIR),$(PACKAGE_LINT_DIR),not found)"
	@echo "ORG_DIR = $(if $(ORG_DIR),$(ORG_DIR),built-in Org)"
