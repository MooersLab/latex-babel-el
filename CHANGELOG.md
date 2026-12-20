# Changelog

All notable changes to latex-babel-el are listed here.
Versions follow the phases of `latex-babel-el-plan.org`.

## Unreleased

- Readability refactor with no change in behavior. Long functions were split into small helpers that each do one job and have a docstring: `latex-babel--read-header-lines` (parse), `latex-babel--format-by-kind` (results), `latex-babel--weave-exports`, `latex-babel--missing-results-warning`, `latex-babel--weave-block-plan`, `latex-babel--apply-edits`, `latex-babel--strip-header-comments`, `latex-babel--weave-to-file` and `latex-babel--report-weave` (weave), `latex-babel--async-emacs-program`, `latex-babel--async-error-tail`, `latex-babel--async-outcome` and `latex-babel--async-cleanup` (async), `latex-babel--async-shows-placeholder-p` and `latex-babel--block-at-marker` (exec), and `latex-babel-edit--buffer-name`, `latex-babel-edit--existing-buffer` and `latex-babel-edit--set-major-mode` (edit).
- New test file test/latex-babel-helpers-test.el with 13 tests of those helpers; the Makefile runs it. 208 tests.
- New `make spell` target (codespell) and `.codespellrc` for the typos that the header check is meant to catch.
- README: GIFs of `:var` with a table, tangling with link comments, and an `:async` run; new "Code layout" and "Related packages" sections; an "Unreleased" row in the update history. The Info manual was rebuilt and now also holds "Code layout", "Related packages", "License" and "Funding".
- `latex-babel.sty` is now dual-licensed under `GPL-3.0-or-later OR LPPL-1.3c`, so it matches the Emacs Lisp code and can still go to CTAN. Before, it was under the LPPL 1.3c alone. The README license section and badges say so.

## 0.12.0 (2026-12-16)

Phase 10, `:async`, the fixes from the second maintainability review and a new Info manual.

- New Info manual, doc/latex-babel.texi, built into doc/latex-babel.info by `make info`. Read it with `C-h i m latex-babel` once the doc folder is on `Info-directory-list`, or with `C-u C-h i doc/latex-babel.info`.

`:async`, the tenth missing org-babel feature.

- A block with `:async yes` runs in a child Emacs (`emacs -Q --batch`) started by `latex-babel-async-start`, so Emacs stays free while it runs. A placeholder stands in its results until the child is done, and then the results are written in the usual way, with `:cache`, `:post`, `:file` and `:file-mode` applied. A marker finds the block again, so edits made while it runs are kept. An error in the block removes the placeholder and shows the message. New file latex-babel-async.el.
- The child gets this Emacs's `load-path` and the variables in `latex-babel-async-variables`; `latex-babel-async-emacs` picks another Emacs program.
- Blocks with a `:session`, Jupyter blocks and blocks whose header arguments cannot be printed still run synchronously, with a message that says why. This is the opposite of Org, whose `:async` runs sessions in the background, because a child Emacs cannot reach a session in this Emacs.
- Weaving and `latex-babel-execute-project` bind `latex-babel--force-sync`, so they still get every result before they write a file.
- `latex-babel-async-cancel` (`C-c , K`) stops running blocks, and `latex-babel-async-wait` waits for them in batch scripts and tests.
- `latex-babel--run-direct` was split so that `latex-babel--finish-direct` turns a raw value into results in both paths.
- New test file test/latex-babel-async-test.el with 10 tests; the Makefile runs it and byte-compiles latex-babel-async.el.

Phase 10: nine more org-babel features that fit without a phase of their own.

- `:file-mode` sets the permissions of a `:file` result. It takes Org's `(identity #o755)`, `o755`, `#o755`, or a bare `755`, which Org reads as a decimal number that is no file mode and latex-babel reads as octal (`latex-babel-file-mode-value`).
- `:results drawer` writes raw fences, as `:results raw` does, because LaTeX has no drawers.
- `:file-desc` becomes the caption of a figure result when the block has no `:caption`, because a caption is what describes a figure in LaTeX.
- `latex-babel-execute-section` (`C-c , s`) runs the blocks, CALL lines and inline calls of the section at point, the LaTeX form of `org-babel-execute-subtree`. A section runs to the next heading of the same or a higher level, so subsections are included (`latex-babel-section-bounds`). `latex-babel-execute-buffer` now shares the same code.
- `latex-babel-goto-named-src-block` (`C-c , g`) jumps to a block by name, with completion over every file of the document; `latex-babel-mark-block` (`C-c , h`) marks the code; `latex-babel-demarcate-block` (`C-c , d`) splits a block at point, copying its `\begin` line and `%#+header:` lines but not its name, or inserts a block outside one.
- `latex-babel-view-src-block-info` (`C-c , I`) shows a block's name, language, lines, results and every header argument it runs with. `latex-babel-check-src-block` (`C-c , C`) reports unknown header arguments, unknown `:results` and `:exports` words and a missing backend.
- The Library of Babel: `latex-babel-lob-ingest` adds the named blocks of an Org file (through `org-babel-lob-ingest`), a LaTeX file or the current buffer to `org-babel-library-of-babel`. Names that the document does not have are looked up there, for `:var`, `:post`, `%#+CALL:` and `\lbcall`. Library blocks run in the asking document and are never cached. Blocks gained a `params` slot for their already parsed header arguments. New file latex-babel-lob.el.
- `latex-babel-completion-at-point`, on `completion-at-point-functions` in `latex-babel-mode`, completes header argument names and fixed values on `%#+header:`, `%#+PROPERTY: header-args` and `%#+CALL:` lines. `latex-babel-insert-header-arg` (`C-c , j`) adds one with completion, and `latex-babel-insert-src-block` (`C-c , <`) inserts an empty block in `latex-babel-template-environment`. New file latex-babel-tools.el holds these commands and the ones above.
- `latex-babel-tangle-jump-to-source` goes from a line of code in a file tangled with `:comments link` to the same line in the document.
- `:comments org` copies the paragraph right above a block into the tangled file as comments, and `:comments both` writes that paragraph and the link comments (`latex-babel-block-prose`). The paragraph stops at a blank line, an `\end{...}` line or a `%#+` line, and `%` comment lines are left out.
- New test file test/latex-babel-tools-test.el with 19 tests; the Makefile runs it and byte-compiles the two new files.

Fixes from the second maintainability review.

- `latex-babel-execute-buffer`, `-execute-section` and `-execute-project` skip a block that has no language, such as a plain `Verbatim` block, as weaving does. Before, such a block stopped the run with "Cannot tell the language". This bug dates back to 0.9.0.
- A failed or cancelled `:async` run puts the block's earlier results back. Before, the placeholder had replaced them and was then removed.
- The message about a failed `:async` run no longer ends with "Process latex-babel-async stderr finished". The child's stderr now goes to a pipe whose sentinel writes nothing.
- A session started with `latex-babel-switch-to-session` or `latex-babel-load-in-session` starts in the folder where its blocks run, the main file's folder or its `:dir`. Before, a session started from a chapter started in the chapter's folder.
- One rule, `latex-babel-block-runnable-p`, decides which blocks a buffer-wide run includes, in the `:eval` context for the run commands and the `:export` context for weaving. Weaving now runs `latex-babel-execute-range` (before `latex-babel--execute-range`) with `:export` instead of a loop of its own, and `latex-babel-execute-inline-buffer` takes the context as a third argument. Two tests cover the rule and the shared loop.
- One core function, `latex-babel-evaluate`, now prepares, checks and runs a block for every command: `C-c C-c`, `:var` references, `%#+CALL:` lines, `\lbinline` and `\lbcall`. It returns a `latex-babel-outcome` with the value, the processed header arguments, the cache hash and whether the value came from the cache. `latex-babel-run-named` returns an outcome too.
- A `%#+CALL:` line on a `:cache yes` block keeps the hash on its own `%#+RESULTS:` line and does not run the block again while the hash matches, as in Org. Before, it ran the block every time.
- One marker-based block walker: `latex-babel-map-src-blocks-editing` moved from latex-babel-parse.el to latex-babel-call.el and is now a thin wrapper of `latex-babel-map-executables-editing` that leaves CALL lines out. It still returns the list of its function's values.
- Cleanups that had slipped back since 0.10.0. `latex-babel-block-at-point-or-error` (parse) replaces seven copies of the same check. tools.el uses the regexps that parse and call define (`latex-babel-header-line-start-regexp`, `latex-babel-property-start-regexp`, `latex-babel-call-line-regexp`) instead of typing its own. Names used across files are public: `latex-babel-executor`, `latex-babel-printable-p`, `latex-babel-cached` and `latex-babel-file-version`. `latex-babel-call-at-point` is the one function for the CALL line at point. `latex-babel-find-named` reads a named table once instead of twice.
- The `latex-babel` customization group is defined in latex-babel-project.el, which every file loads, so each option has its group even when its file is loaded alone. latex-babel-async.el now requires latex-babel-project.el, and latex-babel-polymode.el requires latex-babel. "Dynamic context" in latex-babel-project.el lists `*this*`.
- `latex-babel-lob-ingest` reads a LaTeX file that is not open into a temporary buffer, so it no longer leaves a buffer behind. A new test checks this. 195 tests.
- latex-babel-exec.el is smaller (880 to 739 lines). The session commands (`latex-babel-switch-to-session`, `latex-babel-load-in-session`) moved to the new latex-babel-session.el; the parsing of sections (`latex-babel-section-bounds`, `latex-babel-section-levels`) moved to latex-babel-parse.el; and `latex-babel-next-src-block` and `-previous-src-block` moved to the "Navigation" section of latex-babel-tools.el. `latex-babel-org-buffer-languages` now sits with the other options. Names that the new file shares with exec are public: `latex-babel-prepare-params`, `latex-babel-check-eval`, `latex-babel-run-directory` and `latex-babel-shell-names`. The Makefile compiles latex-babel-session.el.
- Test files follow the source files again. test/latex-babel-phase9-test.el is gone: its CALL-line and `\lbcall` tests are in the new test/latex-babel-call-test.el, its `:wrap` and append tests in test/latex-babel-results-test.el, and its `:post` tests in test/latex-babel-ref-test.el. From test/latex-babel-tools-test.el, the Library of Babel tests moved to the new test/latex-babel-lob-test.el, the `:comments org` and jump-to-source tests to test/latex-babel-noweb-tangle-test.el, the `:results drawer` and `:file-desc` tests to test/latex-babel-results-test.el, and the `:file-mode` and section tests to test/latex-babel-test.el. Shared helpers (`latex-babel-test-in-temp-dir`, `latex-babel-test--file-string`, `latex-babel-test--square`, `latex-babel-test--counter`) live in test/latex-babel-test.el. Each test file now runs on its own. Still 195 tests.
- Five regression tests cover these fixes and a `%#+CALL:` line on a `:cache yes` block, which still runs the block every time. One more test checks that cancelling restores the earlier results. 192 tests.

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
