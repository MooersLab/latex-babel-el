# Changelog

All notable changes to latex-babel-el are listed here.
Versions follow the phases of `latex-babel-el-plan.org`.

## 0.11.0 (2026-12-15)

Phase 9: the org-babel features that a reviewer would most likely notice were missing.

- `:wrap` picks the results environment for one block. A bare `:wrap` uses `latex-babel-results-environment`, `:wrap ENV ARG` writes `\begin{ENV}{ARG}`, and text that starts with `[` or `{` keeps its options. Text results go straight into the environment; tables, lists and figures go inside it.
- `:post` passes a block's result through another named block, as in Org. `*this*` in the reference's arguments stands for the result, and an Emacs Lisp `:post` block can read `*this*` directly. Cycles are caught. The `:post` reference uses the same lookup as `:var`, so the block can be in another file.
- `:results append` and `:results prepend` join new results to the old ones. Tables with the same columns become one table, results in the same environment share it, and anything else goes between raw fences, so the results stay one piece that can be found and replaced.
- `%#+CALL: NAME[INSIDE-HEADER](ARGUMENTS) END-HEADER` lines run a named block with other arguments and write the results under their own `%#+RESULTS: NAME(ARGUMENTS)` line. `C-c C-c` runs the line and `C-c , k` removes its results. New file latex-babel-call.el reads CALL lines.
- `latex-babel-execute-buffer` and evaluation before weaving run source blocks and CALL lines together in buffer order. A call to a block with `:eval never` is skipped. Weaving keeps the results of a call and drops the CALL line.
- Inline calls of named blocks: `\lbcall[headers]{name(args)}\lbresult{...}`, Org's `call_name()`. They run with `C-c C-c`, `C-c , i`, `C-c , b` and weaving with evaluation. `latex-babel.sty` defines `\lbcall` to print nothing.
- Blocks run in a hidden Org buffer (Jupyter) no longer pass `:post` or `:wrap` to Org, because latex-babel applies both itself.
- New test file test/latex-babel-phase9-test.el with 23 tests; the Makefile runs it and byte-compiles latex-babel-call.el.

## 0.10.0 (2026-12-15)

- Inline `\lbinline` calls now run from top to bottom, so a call in a `:session` can use what an earlier call set up.
- `latex-babel-execute-buffer` skips blocks whose `:eval never` or `:eval no` comes from a `%#+PROPERTY` line, instead of stopping with an error.
- `latex-babel-execute-buffer` skips inline calls with `:eval never` or `:eval no`, instead of stopping with an error.
- One test, `latex-babel-eval-allowed-p`, now decides for every command whether a block may run.
- Three regression tests cover these fixes.
- Header arguments are merged in one place, `latex-babel-block-raw-params`, which running, noweb, tangling, weaving and inline calls all use.
- `latex-babel-map-src-blocks-editing` walks the blocks with markers, so commands that insert results get fresh positions; `latex-babel-execute-buffer` and evaluation before weaving both use it.
- The load order now goes one way: `latex-babel-execute-inline` and `latex-babel-execute-inline-buffer` moved from latex-babel-inline.el to latex-babel-exec.el, `latex-babel-master-header-args` moved to latex-babel-parse.el, and tangle and weave load exec directly.
- Names that several files share are public now: `latex-babel-active-master`, `latex-babel-begin-regexp`, `latex-babel-results-line-regexp`, `latex-babel-resolve-include`, `latex-babel-same-file-p`, `latex-babel-source-file` and `latex-babel-inline-to-block`.
- Regexps that several files used are defined once: `latex-babel-name-line-regexp`, `latex-babel-single-line-result-regexp`, `latex-babel-include-regexp` and `latex-babel-commented-out-p`; the two results formatters share one environment wrapper.
- One indentation rule: the parser, the edit buffer and detangle all use the indentation that every body line shares (`latex-babel-common-indent`). Detangle used the first line's indentation before, so a block whose first line was indented more than the rest came back changed.
- Faster multi-file documents: each command keeps a cache of file text, include lists, the main file's `%#+PROPERTY` lines and resolved file names (`latex-babel-with-lookup-cache`). Entries are keyed by modification time and size, or by a buffer's edit counter, so a file that changes is read again. On a test document of 31 files and 1,200 blocks, running one chapter went from 1.9 to 0.76 seconds and tangling the whole document from 1.75 to 0.72 seconds.
- Less hidden state: weaving passes its warnings and the list of project files as return values and arguments instead of through variables, the unused `latex-babel--no-shebang` is gone, and the remaining context variables are listed in one "Dynamic context" section of latex-babel-project.el.
- The package byte-compiles again on Emacs 30 and later. `define-polymode` in latex-babel-polymode.el expands into a call to the obsolete `easy-mmode-define-keymap`, and that warning stopped `make compile`, which treats warnings as errors. The warning is now silenced around that one form. This failure made every CI run on Emacs 30.2, 31.1 and snapshot fail.

## 0.9.0 (2026-12-14)

- Jupyter kernels through emacs-jupyter: blocks whose language matches `latex-babel-org-buffer-languages` (by default `jupyter` and `jupyter-LANG`) run synchronously (`:async no`) in a hidden Org buffer.
- Their Org text results go into `\begin{minted}{org}` under `%#+RESULTS:`; `latex-babel-org-results-environment` changes the environment.
- `:results org` gives the same minted org results for any language.
- A `\begin` line right under `%#+RESULTS:` is never read as a source block.
- README: Jupyter section, `images/jupyterOrg.gif` and `images/jupyterPdf.png`.

## 0.8.0 (2026-12-14)

- Documents split over several files: the main file comes from a `%!TEX root` comment or AUCTeX's `TeX-master`.
- `:var` and noweb references look in every file of the document, and `FILE.tex:NAME` names a file directly.
- `:noweb-ref` blocks are joined across files, and chapters inherit the main file's `%#+PROPERTY` lines.
- Code runs in the main file's folder, and `:file` and `:tangle` paths start there.
- Weaving and compiling handle every file; `latex-babel-execute-project` (`C-c , B`) and `latex-babel-tangle-project` (`C-c , T`) are new, and so is `latex-babel-find-master-file` (`C-c , f`).
- Link comments in tangled files name the document relative to the tangled file.
- Detangle opens documents without a major mode, so a broken TeX mode cannot stop it.
- README: screenshots and GIFs in `images/` (CC BY 4.0), badges, update history, funding, and straight.el install examples.

## 0.7.0 (2026-12-14)

- Release preparation: GitHub Actions CI on Emacs 29.4, 30.2, 31.1 and the development snapshot, plus one run against the newest Org from GNU ELPA.
- `make lint` runs package-lint, and `make deps` installs package-lint, polymode and ESS into `.deps`.
- `make checkdoc` now fails when checkdoc prints a warning.
- `latex-babel-compile` adds the package folder to `TEXINPUTS`, so LaTeX finds `latex-babel.sty` without a copy beside the document.
- New command `latex-babel-copy-sty` copies `latex-babel.sty` into a folder, for AUCTeX or latexmk runs outside Emacs.
- MELPA recipe draft in `melpa/latex-babel`, LICENSE file and `.gitignore`.

## 0.6.0 (2026-12-14)

- `C-c '` edits a block in its language's major mode in a separate buffer.
- Inline code with `\lbinline[opts]{lang}{code}` and `\lbresult{...}`; `C-c , i` runs every inline call.
- Optional polymode support in `latex-babel-polymode.el`.

## 0.5.0 (2026-12-14)

- Weaving to `NAME-woven.tex` with `:exports`, compiling with latexmk, an AUCTeX command and an example `latexmkrc`.

## 0.4.0 (2026-12-14)

- Noweb references, tangling with `:comments link`, and detangling.

## 0.3.0 (2026-12-14)

- `:cache yes`, sessions for Python, R and shell, and the session commands.

## 0.2.0 (2026-12-14)

- Tables, lists, raw LaTeX, files and figures as results, `:var` references and file-wide header arguments.

## 0.1.0 (2026-12-14)

- Parser, executor through org-babel backends, verbatim results, `C-c C-c` and the minor mode.
