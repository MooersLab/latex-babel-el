# latex-babel-el

[![test](https://github.com/MooersLab/latex-babel-el/actions/workflows/test.yml/badge.svg)](https://github.com/MooersLab/latex-babel-el/actions/workflows/test.yml)
[![License: GPL v3+](https://img.shields.io/badge/License-GPL%20v3%2B-blue.svg)](LICENSE)
[![Style file: GPL v3+ or LPPL 1.3c](https://img.shields.io/badge/latex--babel.sty-GPL%20v3%2B%20or%20LPPL%201.3c-blue.svg)](#license)
[![Images: CC BY 4.0](https://img.shields.io/badge/Images-CC%20BY%204.0-lightgrey.svg)](images/LICENSE)
[![Emacs 29.1+](https://img.shields.io/badge/Emacs-29.1%2B-7F5AB6.svg?logo=gnu-emacs&logoColor=white)](https://www.gnu.org/software/emacs/)
[![Org 9.6+](https://img.shields.io/badge/Org-9.6%2B-77AA99.svg)](https://orgmode.org/)
[![Version](https://img.shields.io/badge/version-0.12.0-green.svg)](latex-babel.el)

As part of our long-term program to make LaTeX more attractive to Org mode users by including convenient Org mode features, we created this package to support polyglot literate programming in LaTeX.
This is probably the most significant component of our long-term program.
Presently there is only support for single-language literate programming via pythontex.
The LaTeX ecosystem needs support for polyglot literate programming.
Our approach is limited in scope to the Emacs text editor.
However, this package should run inside of VS Code through the scimax4vscode package by John Kitchin.
Our approach builds on the approach used with org-babel for Org mode.

Org-babel-style literate programming in LaTeX buffers.
Write a `minted`, `lstlisting`, `Verbatim` or `lbsrc` block in a `.tex` file, press `C-c C-c` inside it, and the results appear below the block.
The package reuses the language backends that ship with Org (`ob-python`, `ob-R`, `ob-shell` and the rest), so every language that org-babel supports works here.

Status: version 0.12.0, phases 1 to 10 of the plan in `latex-babel-el-plan.org`, plus Jupyter kernels and `:async`.
Every org-babel feature in the comparison with Org 9.8 is now supported or partly supported.
The manual is also available in Info: see [The Info manual](#the-info-manual).
See `examples/demo.tex` for a document that was run with `latex-babel-execute-buffer`.

## Table of contents

- [Screenshots](#screenshots)
- [Example](#example)
- [Installation](#installation)
  - [use-package with :vc](#use-package-with-vc-emacs-30-or-newer)
  - [straight.el](#straightel)
  - [Manual installation](#manual-installation)
  - [The Info manual](#the-info-manual)
- [Keys in `latex-babel-mode`](#keys-in-latex-babel-mode)
- [How it compares with knitr and PythonTeX](#how-it-compares-with-knitr-and-pythontex)
- [What results look like](#what-results-look-like)
  - [Choosing the environment with `:wrap`](#choosing-the-environment-with-wrap)
  - [Keeping old results with `:results append`](#keeping-old-results-with-results-append)
- [Passing data with `:var`](#passing-data-with-var)
- [Post-processing with `:post`](#post-processing-with-post)
- [Calling a block again with `%#+CALL:`](#calling-a-block-again-with-call)
- [The Library of Babel](#the-library-of-babel)
- [Finding, checking and writing blocks](#finding-checking-and-writing-blocks)
- [Running a block in the background with `:async`](#running-a-block-in-the-background-with-async)
- [Tangling](#tangling)
- [Weaving and compiling](#weaving-and-compiling)
- [Documents split over several files](#documents-split-over-several-files)
- [Editing a block with `C-c '`](#editing-a-block-with-c-c-)
- [Inline code](#inline-code)
- [Jupyter kernels](#jupyter-kernels)
  - [Troubleshooting the zmq module](#troubleshooting-the-zmq-module)
- [Tests](#tests)
- [Update history](#update-history)
- [Related packages](#related-packages)
- [License](#license)
- [Funding](#funding)

## Screenshots

The screenshots show Emacs with `poly-latex-babel-mode`, so the Python code inside each `minted` block is highlighted as Python.
The line at the bottom of each picture names the key that was pressed.

### Running a block

`C-c C-c` inside a block runs it with org-babel's Python backend.
A list of rows comes back as a booktabs `tabular` under a `%#+RESULTS:` line.

![C-c C-c runs a Python block and inserts a booktabs table](images/runBlock.gif)

### Inline code

`\lbinline` puts a computed value in the middle of a sentence.
Here the call reads the table above with `:var` and writes the mean into `\lbresult{...}`.

![C-c C-c on an inline call writes the value into lbresult](images/inlineCode.gif)

### Passing a table with `:var`

A named booktabs table in the document becomes a Python list of rows.

With `C-c C-c`, the doubled rows come back as a new booktabs table.

![A Python block reads a named LaTeX table through :var and returns a booktabs table](images/varTable.gif)

### Editing in the language's own mode

`C-c '` opens the code in `python-mode` in a separate buffer, and `C-c '` again puts it back.

![The edit buffer round trip with C-c quote](images/editBuffer.gif)

### Tangling with links back to the document

`C-c , t` writes every block with a `:tangle` target to its file.
With `:comments link`, each piece names its block, so `latex-babel-detangle` can copy edits back.

![C-c , t tangles two blocks into bragg.py with link comments](images/tangleLinks.gif)

### Running a block in the background

A block with `:async yes` runs in a second Emacs.
A placeholder stands in its results, you can keep editing, and the real results replace the placeholder when the block is done.

![An :async block shows a placeholder and then its results while the document is edited](images/asyncRun.gif)

### A document split over several files

The chapter on the right has `%!TEX root = ../main.tex`, so `:var lam=wavelength` finds the block in `main.tex`.

![A chapter file reads a value from a block in the main file](images/multiFile.png)

### Jupyter kernels

A block with `:lang jupyter-python` (or `jupyter` with `:kernel`) runs through emacs-jupyter, and its Org text comes back inside a minted `org` block.

![A Jupyter block whose Org results land in a minted org block](images/jupyterOrg.gif)

This animation was recorded in a sandbox without a Jupyter kernel.
For the recording, `jupyter-python` was pointed at Org's `ob-python`, which returns the same kind of Org text (`: ` lines) through the same hidden Org buffer.
With emacs-jupyter installed, the real kernel answers instead.

### The compiled PDF

`C-c , m` weaves the document and runs latexmk.
The `%#+` lines are gone, the code is typeset by minted, the table by booktabs, and the inline value sits in the sentence.

![The PDF compiled from the woven document](images/compiledPdf.png)

## Example

```latex
%#+name: answer
%#+header: :results output :session py
\begin{minted}{python}
x = 21
print(x * 2)
\end{minted}
%#+RESULTS: answer
\begin{lbresults}
42
\end{lbresults}
```

The `%#+` lines are LaTeX comments, so the document compiles without Emacs.
Load `latex-babel.sty` for the `lbsrc` and `lbresults` environments, or set `latex-babel-results-environment` to `"verbatim"`.

## Installation

latex-babel needs Emacs 29.1 or newer and Org 9.6 or newer.
Until the package is on MELPA, install it from GitHub with one of the methods below.

### use-package with :vc (Emacs 30 or newer)

The built-in `:vc` keyword clones the repository, including `latex-babel.sty`.

```elisp
(use-package latex-babel
  :vc (:url "https://github.com/MooersLab/latex-babel-el" :rev :newest)
  :hook ((LaTeX-mode latex-mode) . latex-babel-mode))
```

On Emacs 29, run `M-x package-vc-install RET https://github.com/MooersLab/latex-babel-el RET` once.
Once the package is on MELPA, `M-x package-install RET latex-babel RET` will do.

### straight.el

List `latex-babel.sty` in `:files`, so straight.el keeps the style file next to the code, where `latex-babel-compile` and `latex-babel-copy-sty` look for it.

```elisp
(straight-use-package
 '(latex-babel :type git :host github
               :repo "MooersLab/latex-babel-el"
               :files ("*.el" "latex-babel.sty")))
(add-hook 'LaTeX-mode-hook #'latex-babel-mode)
```

With use-package and straight.el together, the same recipe goes under `:straight`.

```elisp
(use-package latex-babel
  :straight (:type git :host github
             :repo "MooersLab/latex-babel-el"
             :files ("*.el" "latex-babel.sty"))
  :hook ((LaTeX-mode latex-mode) . latex-babel-mode)
  :config
  (org-babel-do-load-languages 'org-babel-load-languages
                               '((python . t) (R . t) (shell . t) (emacs-lisp . t))))
```

### Manual installation

With a local clone, add it to the load path instead.

```elisp
(add-to-list 'load-path "/path/to/latex-babel-el")
(require 'latex-babel)
(org-babel-do-load-languages 'org-babel-load-languages
                             '((python . t) (shell . t) (emacs-lisp . t)))
(add-hook 'LaTeX-mode-hook #'latex-babel-mode)   ; AUCTeX
(add-hook 'latex-mode-hook #'latex-babel-mode)   ; built-in mode
```

### Where LaTeX finds latex-babel.sty

`latex-babel.sty` is installed with the Emacs Lisp files.
`C-c , m` (`latex-babel-compile`) tells LaTeX to look in that folder, so nothing else is needed there.
For AUCTeX or latexmk runs outside Emacs, `M-x latex-babel-copy-sty` copies the style file next to the document.
`latex-babel-sty-file` returns its full name, if you prefer to add the folder to `TEXINPUTS` yourself.

### The Info manual

This README is also an Info manual, `doc/latex-babel.info`, so you can read it inside Emacs with `C-h i`.
A package installed from MELPA puts the manual in the Info directory, so `C-h i m latex-babel RET` opens it.
With straight.el or a local clone, add the `doc` folder to the Info path:

```elisp
(with-eval-after-load 'info
  (add-to-list 'Info-directory-list "/path/to/latex-babel-el/doc/"))
```

You can also open the file once with `C-u C-h i` and its path.
`make texi` remakes `doc/latex-babel.texi` from this README with pandoc, and `make info` builds the Info file from it with makeinfo.

## Keys in `latex-babel-mode`

| Key         | Command                                                          |
|-------------|------------------------------------------------------------------|
| `C-c C-c`   | Run the block, `%#+CALL:` line, `\lbinline` or `\lbcall` at point. Elsewhere, run the usual command. |
| `C-c '`     | Edit the block at point in its language's mode. Elsewhere, run the usual command. |
| `C-u C-c C-c` | Run the block even when its cached results are up to date.     |
| `C-c , e`   | `latex-babel-execute-src-block`                                  |
| `C-c , b`   | `latex-babel-execute-buffer` (blocks and `%#+CALL:` lines in order; skips `:eval never`) |
| `C-c , n`   | `latex-babel-next-src-block`                                     |
| `C-c , p`   | `latex-babel-previous-src-block`                                 |
| `C-c , k`   | `latex-babel-remove-result` (also on a `%#+CALL:` line)          |
| `C-c , z`   | `latex-babel-switch-to-session` (`C-u` loads `:var` values first) |
| `C-c , l`   | `latex-babel-load-in-session` (send the block to its session)     |
| `C-c , c`   | `latex-babel-clear-cache`                                         |
| `C-c , t`   | `latex-babel-tangle` (`C-u` tangles to one file only)              |
| `C-c , w`   | `latex-babel-weave` (`C-u` runs the blocks first)                  |
| `C-c , m`   | `latex-babel-compile` (weave, then latexmk; `C-u` runs blocks first) |
| `C-c , v`   | `latex-babel-expand-src-block` (show the block with noweb expanded) |
| `C-c , i`   | `latex-babel-execute-inline-buffer` (run every inline call)        |
| `C-c , B`   | `latex-babel-execute-project` (run every file of the document)      |
| `C-c , T`   | `latex-babel-tangle-project` (tangle every file of the document)    |
| `C-c , f`   | `latex-babel-find-master-file` (visit the main file)                |
| `C-c , s`   | `latex-babel-execute-section` (run the blocks of the current `\section`, with its subsections) |
| `C-c , g`   | `latex-babel-goto-named-src-block` (jump to a block by name, in any file of the document) |
| `C-c , h`   | `latex-babel-mark-block` (mark the code of the block)               |
| `C-c , d`   | `latex-babel-demarcate-block` (split the block at point; outside a block, insert one) |
| `C-c , I`   | `latex-babel-view-src-block-info` (name, language and header arguments) |
| `C-c , C`   | `latex-babel-check-src-block` (look for unknown header arguments)   |
| `C-c , j`   | `latex-babel-insert-header-arg` (add a header argument with completion) |
| `C-c , <`   | `latex-babel-insert-src-block` (insert an empty block)              |
| `C-c , K`   | `latex-babel-async-cancel` (stop every `:async` block that is running) |
| `M-TAB`     | `completion-at-point` completes header arguments on `%#+header:` lines |

## How it compares with knitr and PythonTeX

| Tool        | Languages                | Where code runs          | Results live in       |
|-------------|--------------------------|--------------------------|-----------------------|
| knitr       | R first, others through engines | when the `.Rnw` file is knitted | the generated `.tex` |
| PythonTeX   | Python, plus a few others | during the LaTeX run     | PythonTeX's cache     |
| latex-babel | every org-babel language  | in Emacs, block by block, or at weave time | the `.tex` source itself |

Because the results are written into the document, a co-author without Emacs can still compile it.

## What results look like

| Value or header                          | Inserted LaTeX                                                     |
|------------------------------------------|--------------------------------------------------------------------|
| string, number, `:results output`        | `lbresults` verbatim environment                                   |
| list of lists, `:results table`          | booktabs `tabular` (header row when the second row is `hline`)     |
| table plus `:caption` or `:label`        | `table` float with `\centering`, `\caption` and `\label`          |
| `:results list`                          | `itemize`                                                          |
| `:results raw`, `latex` or `drawer`      | the text itself, between `%#+begin_raw_results` fences             |
| `:results file :file x.png`              | `\includegraphics` (`:width`, `:caption`, `:label` add options; `:file-desc` is the caption when there is no `:caption`) |
| `:file-mode o755`                        | the file gets those permissions, as with `chmod 755`               |
| `:results file :file x.tex`              | `\input{x}`                                                        |
| `:results file :file x.txt`              | `\VerbatimInput{x.txt}`                                            |
| `:results silent` or `none`              | nothing in the buffer                                              |
| `:wrap ENV` or `:wrap ENV ARG`           | text results in `\begin{ENV}{ARG}`; tables, lists and files inside `\begin{ENV}` |
| `:results append` or `prepend`           | new results joined to the old ones instead of replacing them       |

Table cells are escaped for LaTeX. Set `latex-babel-escape-table-cells` to nil when cells hold LaTeX markup on purpose.

LaTeX has no drawers, so `:results drawer` writes the same raw fences as `:results raw`.
Write `:file-mode` as `o755` or `#o755`, or as Org's `(identity #o755)`.
A bare `755` also works, because Org reads it as the decimal number 755, which is no file mode, and latex-babel reads such a number as octal.

### Choosing the environment with `:wrap`

`:wrap` lets one block pick its own results environment, as `#+begin_ENV` does in Org.
`latex-babel-results-environment` stays the default for every other block.

```latex
%#+header: :results output :wrap minted python
\begin{minted}{python}
print("def f(x):\n    return 2 * x")
\end{minted}
%#+RESULTS:
\begin{minted}{python}
def f(x):
    return 2 * x
\end{minted}
```

- A bare `:wrap` uses `latex-babel-results-environment` (by default `lbresults`).
- `:wrap ENV` writes `\begin{ENV}`, and `:wrap ENV ARG` writes `\begin{ENV}{ARG}`.
- Text that starts with `[` or `{` is copied as it is, so `:wrap Verbatim[frame=single]` and `:wrap minted[linenos]{python}` keep their options.
- Text results (output, values, `:results raw` and Org text) go straight into the environment without escaping, so pick a verbatim environment for program output.
- Tables, lists and figures are formatted as usual and then placed inside the environment, so `:wrap center` centers a booktabs table.

### Keeping old results with `:results append`

With `:results append`, each run adds its results below the old ones instead of replacing them, like adding a line to a lab notebook instead of tearing out the page.
`:results prepend` puts the newest results first.
The results of one block stay one piece of LaTeX, so latex-babel can still find, replace and read them.

- Two booktabs tables with the same columns become one table, and the new rows go below (or above) the old rows.
- Two results in the same environment, such as two `lbresults` outputs or two `itemize` lists, share one environment.
- Results of different kinds go together between `%#+begin_raw_results` and `%#+end_raw_results` fences.

Change the header back to `:results replace`, or leave out append, to replace everything with one fresh result.

## Passing data with `:var`

```latex
%#+name: measurements
\begin{tabular}{lr}
\toprule
sample & value \\
\midrule
A & 1.5 \\
\bottomrule
\end{tabular}

%#+header: :var data=measurements :colnames yes
\begin{minted}{python}
[[name, 2 * v] for name, v in data]
\end{minted}
```

A `:var` value can be a literal (`n=5`, `s="text"`, `l='(1 2)`), the name of a source block (the block runs), the name of a `tabular` (also inside a `table` float), or the name on a `%#+RESULTS:` line.
As in Org, `name(n=3)` passes arguments to a block and `name[1:2,0]` picks rows and columns.
Circular references are caught.

## Post-processing with `:post`

`:post` passes a block's result through a second named block before it is written, like a darkroom print that goes through one more bath before it is hung up.
The value is a reference, as for `:var`, and the special value `*this*` stands for the first block's result.

```latex
%#+name: round-to
%#+header: :var x=0 :var digits=2
\begin{minted}{elisp}
(/ (round (* x (expt 10 digits))) (float (expt 10 digits)))
\end{minted}

%#+header: :post round-to(x=*this*, digits=1)
\begin{minted}{python}
return 22 / 7
\end{minted}
%#+RESULTS:
\begin{lbresults}
3.1
\end{lbresults}
```

Arguments can also be given by position, as in `:post round-to(*this*, 1)`.
The `:post` block can be in another file of the document, and its result is written with the first block's `:results`, `:wrap` and other header arguments.
`*this*` has a value only inside the arguments of a `:post` reference; an Emacs Lisp `:post` block can also read the variable `*this*` directly.

## Calling a block again with `%#+CALL:`

A `%#+CALL:` line runs a named block again with other arguments, as Org's `#+CALL:` does.
It is a recipe card that says "make the soup from page 12, but with twice the salt".

```latex
%#+name: square
%#+header: :var x=2
\begin{minted}{python}
return x * x
\end{minted}

%#+CALL: square(x=4)
%#+RESULTS: square(x=4)
\begin{lbresults}
16
\end{lbresults}
```

Press `C-c C-c` on the CALL line to run it.
The results get their own `%#+RESULTS:` line named after the call, so several calls of one block keep separate results.
The full syntax is Org's, `%#+CALL: NAME[INSIDE-HEADER](ARGUMENTS) END-HEADER`, as in `%#+CALL: square[:results raw](5) :wrap center`.
Arguments are `NAME=VALUE` pairs or plain values that fill the block's `:var` arguments in order, and the parentheses may be left out when there are none.
The named block can be in another file of the document, or named as `FILE.tex:NAME`.

`C-c , b` runs source blocks and CALL lines together from top to bottom, so a CALL line sees fresh results from the blocks above it.
A call to a block with `:eval never` is skipped.
Weaving drops the CALL line and keeps its results, as Org exports the results of a call.
CALL lines always run; `:cache yes` on the named block does not apply to them yet.

To call a named block in the middle of a sentence, use `\lbcall`, Org's `call_name()`:

```latex
The area is \lbcall{square(x=3)}\lbresult{9} square meters.
```

`C-c C-c` on `\lbcall` (or `C-c , i` for every inline call) writes the value into `\lbresult`.
Header arguments go in an optional first argument, as in `\lbcall[:results raw]{square(x=3)}`.
`latex-babel.sty` makes `\lbcall` print nothing, so the reader sees only the value.

## The Library of Babel

The Library of Babel is a shelf of named blocks that every document can borrow from, like a lab's shared protocol binder.
latex-babel reads the same shelf as Org, `org-babel-library-of-babel`, so one library serves Org files and LaTeX documents alike.

```elisp
(latex-babel-lob-ingest "~/lib/library.org")  ; named blocks of an Org file
(latex-babel-lob-ingest "~/lib/library.tex")  ; %#+name: blocks of a LaTeX file
```

Put these lines in your init file, or run `M-x latex-babel-lob-ingest`; with no file, it adds the named blocks of the current buffer.
A name that the document does not have, in any of its files, is then looked up in the library.
That works for `:var`, `:post`, `%#+CALL:` lines and `\lbcall`.
A library block runs in the document that asks for it, so its `:file` results and `:dir` start from that document's folder.
A block in the document hides a library block with the same name.
Library blocks are never cached, because they have no place in a buffer to keep results.

## Finding, checking and writing blocks

These commands are the latex-babel forms of Org's `C-c C-v` commands.

- `C-c , s` runs every block, CALL line and inline call of the section at point, as Org's `org-babel-execute-subtree` does. The section starts at the nearest `\part`, `\chapter`, `\section`, `\subsection`, `\subsubsection`, `\paragraph` or `\subparagraph` above point and ends at the next heading of the same or a higher level, so a `\section` includes its subsections. Before the first heading, the section is the preamble and the text up to that heading.
- `C-c , g` jumps to a block by name, with completion over every named block of the document. A block in another file opens that file. `C-u C-SPC` goes back.
- `C-c , h` marks the code of the block, for example to copy it.
- `C-c , d` splits the block at the current line into two blocks. The second block gets the same `\begin` line and `%#+header:` lines, but no name. Outside a block, it inserts an empty block.
- `C-c , I` shows the block's name, language, lines and every header argument it runs with, including Org's defaults and `%#+PROPERTY` lines, without running anything.
- `C-c , C` checks the block for header arguments that neither Org, the language's backend nor latex-babel knows, for unknown `:results` and `:exports` words, and for a missing backend. It catches typos such as `:reslts`.
- `M-TAB` (`completion-at-point`) completes header argument names after a colon on `%#+header:`, `%#+PROPERTY: header-args` and `%#+CALL:` lines, and the words of `:results`, `:exports` and the other arguments with a fixed set of values.
- `C-c , j` adds a header argument to the block at point on a new `%#+header:` line, with the same completion.
- `C-c , <` inserts an empty block after asking for the language and an optional name, as Org's `<s TAB` template does. The language is written the way the environment expects: as the argument of `minted` and `lbsrc`, as `language=` for `lstlisting`, and as a `:lang` header for `Verbatim`. `latex-babel-template-environment` sets the environment (by default `minted`).

## File-wide defaults

```latex
%#+PROPERTY: header-args :results output
%#+PROPERTY: header-args:python :session main
```

The block's own `%#+header:` lines win over these.
With a Python `:session`, write the value as the last expression, not with `return`, because that is how ob-python sessions work.

## Sessions

`:session NAME` keeps one interpreter running between blocks, so a variable set in one block is visible in the next.
The language backend from Org runs the session, so sessions work for every language whose ob- library supports them.
The tests check Python, bash and R (R sessions need ESS).
`C-c , z` opens the session buffer of the block at point.

## Running a block in the background with `:async`

With `:async yes`, `C-c C-c` starts the block and gives Emacs back to you at once, so you can keep writing while a long fit or simulation runs.
The results of the block read `latex-babel: running asynchronously` until the block is done, and then the real results replace them.

```latex
%#+header: :async yes
\begin{minted}{python}
import time
time.sleep(20)
return 42
\end{minted}
```

The block runs in a second Emacs that latex-babel starts with `emacs -Q --batch`, like a sample that you put in the centrifuge while you go back to the bench.
That Emacs gets the same `load-path` as yours and the values of the variables in `latex-babel-async-variables`, such as `org-babel-python-command`.
Add a variable there when a language backend needs a setting from your init file.
`latex-babel-async-emacs` names another Emacs program to use.

Some blocks still run in your Emacs, with a message that says why:

- a block with a `:session`, because the session lives in your Emacs and the second Emacs cannot reach it;
- Jupyter blocks, which already run through a hidden Org buffer;
- blocks whose header arguments cannot be written out as text for the second Emacs.

Org's own `:async` works the other way round: it runs Python, R and shell *sessions* in the background.
latex-babel covers the blocks without a session, which are the ones that a separate process can run on its own.

Weaving, `latex-babel-compile` and `C-c , B` always run `:async` blocks at once, because they need every result before they write a file.
`C-c , b` starts each `:async` block in the background and goes on with the next block.
`:cache`, `:post`, `:file`, `:results append` and `:results prepend` work as for other blocks; with `append` or `prepend` no placeholder is written, so the old results stay in place.
Text that you type above or below the block while it runs is kept.
If the code signals an error, or you stop the block, the earlier results come back and the message area says what happened.
`C-c , K` (`latex-babel-async-cancel`) stops every block that is still running.
In a batch script, call `(latex-babel-async-wait)` before you save the file.

## Caching

With `:cache yes` the results line carries a SHA-1 fingerprint of the code, its `:var` inputs, and the header arguments that change the result:

```latex
%#+RESULTS[4f1c0a...]: fit
```

When the fingerprint still matches, `C-c C-c` and `C-c , b` do not run the block again, and a `:var` reference to the block reads the stored results.
Editing the code or an input table changes the fingerprint.
`C-u C-c C-c` runs the block anyway, and `C-c , c` removes every stored fingerprint.

## Noweb references

With `:noweb yes`, a line such as `<<load-data>>` is replaced by the body of the block named `load-data`, or by every block with `:noweb-ref load-data`, joined in order.
`<<load-data()>>` runs the block and inserts its result, and `<<square(n=3)>>` passes arguments.
Text in front of a reference repeats on each inserted line, so indentation and comment markers are kept.

```latex
%#+name: helper
\begin{minted}{python}
def sq(v):
    return v * v
\end{minted}

%#+header: :noweb yes :tangle analysis.py
\begin{minted}{python}
<<helper>>
print(sq(4))
\end{minted}
```

`:noweb tangle` expands references only when tangling, and `:noweb eval` only when running.
Circular references are caught.
With `:cache yes`, a change in an included block also changes the fingerprint of the block that includes it.

## Tangling

`C-c , t` writes every block that has a `:tangle` target to its file.
Blocks for the same file are joined in document order.

| Header                 | Effect                                                                        |
|------------------------|-------------------------------------------------------------------------------|
| `:tangle yes`          | write to the document name with the language extension, such as `paper.py`   |
| `:tangle path/x.py`    | write to that file, relative to the document                                  |
| `:mkdirp yes`          | create missing folders                                                        |
| `:shebang #!/bin/sh`   | add the line at the top and make the file executable                          |
| `:comments link`       | wrap each block in begin and end comments that name the document and the block |
| `:comments org`        | copy the paragraph of prose above the block into the file as comments         |
| `:comments both`       | both of the above                                                             |
| `:var n=4`             | write the assignment in the target language before the code                   |
| `:padline no`          | no blank line between blocks                                                  |

For a whole document, use a file-wide default such as `%#+PROPERTY: header-args:python :tangle yes`.
From a shell or Makefile, run `emacs --batch -L /path/to/latex-babel-el -l latex-babel --eval '(latex-babel-tangle-file "paper.tex")'`.

### Detangling

When a file was tangled with `:comments link`, open it, edit the code, and run `M-x latex-babel-detangle`.
Each block between its begin and end comments is copied back into the document, and the original indentation is kept.
Save the document afterward to keep the change.
Blocks are matched by their `%#+name:`, or by their position in the document when they have no name, so name the blocks you plan to detangle.

### Jumping from tangled code to the document

In a file tangled with `:comments link`, put point on a line of code and run `M-x latex-babel-tangle-jump-to-source`, the latex-babel form of `org-babel-tangle-jump-to-org`.
The document opens at the same line and column of the block.
The line is exact when the block has no `:var` assignments or noweb references that tangling expanded.
Bind the command to a key in the modes of your tangled files, for example `(define-key python-mode-map (kbd "C-c j") #'latex-babel-tangle-jump-to-source)`.

### Prose as comments with `:comments org`

With `:comments org`, the paragraph right above the block is copied into the tangled file as comment lines, so the code keeps its explanation.
Org copies the text of the heading's section; LaTeX has no such unit, so latex-babel takes the nearest paragraph, which is usually the sentence that introduces the block.
The paragraph runs upward from the block's header lines to the next blank line.
It stops early at an `\end{...}` line or a `%#+` line, which belong to an earlier block or its results, so a block right below another block gets no prose.
LaTeX comment lines that start with `%` are left out, and the text is copied as written, with its markup.

## Weaving and compiling

The document `paper.tex` keeps the code, the header comments and the results.
Weaving writes `paper-woven.tex`, which is what LaTeX compiles; `paper.tex` itself is never changed.
For each block, `:exports` decides what the reader sees.

| `:exports`        | In the woven file           |
|-------------------|-----------------------------|
| `code` (default)  | the code only               |
| `results`         | the results only            |
| `both`            | the code, then the results  |
| `none`            | nothing                     |

All `%#+` lines are removed, and ordinary `%` comments stay.
In shown code, noweb references are expanded with `:noweb yes`, removed with `:noweb strip-export`, and left as written otherwise.
A block that should show results but has none produces a warning that names its line.

By default the weave uses the results already in the document, so no code runs.
With `C-u`, or with `latex-babel-weave-evaluate` set to t, the blocks run first in a copy of the document; blocks with `:eval no-export` or `never-export` are skipped, and up-to-date cached blocks are not run again.

There are three ways to compile.
In each, the PDF keeps the document's name (`paper.pdf`), because latexmk is called with `-jobname`.

1. `C-c , m` saves, weaves and runs latexmk in a `*compilation*` buffer.
   The options come from `latex-babel-latexmk-options` (default `-pdf -interaction=nonstopmode -shell-escape`; minted needs `-shell-escape`).
2. AUCTeX: add `(add-hook 'LaTeX-mode-hook #'latex-babel-auctex-setup)`.
   A new `LaTeX-Babel` entry appears in AUCTeX's `C-c C-c` menu, and AUCTeX's View command finds the PDF as usual.
3. latexmk on its own: copy `examples/latexmkrc` next to the document and edit its two paths.
   Then `latexmk paper.tex` weaves before every pdflatex run, and `LATEX_BABEL_EVALUATE=1 latexmk paper.tex` runs the blocks too.

Error line numbers in the LaTeX log refer to `paper-woven.tex`.
Files pulled in with `\input`, `\include` or `\subfile` are woven too; see the next section.

## Documents split over several files

A thesis or a book is often one main file that pulls in chapter files with `\input`, `\include` or `\subfile`.
latex-babel treats such a document as one.
Think of the main file as the table of contents of a binder: it does not hold the chapters, but it says which ones belong and in what order.

A chapter finds its main file in one of two ways.

```latex
%!TEX root = ../main.tex
```

The comment above goes in the first lines of the chapter.
AUCTeX users can instead set `TeX-master` as a file-local variable, which AUCTeX does when it asks for the master file.
A file with neither is its own main file.

What follows from the main file:

| Feature               | Behaviour in a document of several files                                                  |
|-----------------------|-------------------------------------------------------------------------------------------|
| `:var` and noweb      | A name not found in the current file is looked up in the other files, in reading order.   |
| `:var` with a file    | `:var x=ch/data.tex:table1` looks only in that file.                                      |
| `:noweb-ref`          | Blocks with the same `:noweb-ref` are joined across all files, in reading order.          |
| `%#+PROPERTY`         | Chapters inherit the main file's header arguments, and their own lines override them.     |
| Folder                | Code runs in the main file's folder, and `:file` and `:tangle` paths start there, as LaTeX's do. |
| `C-c , B`             | Runs every file, from the main file down. Files that were not open are saved and closed; open files keep their new results unsaved for review. |
| `C-c , w` and `C-c , m` | Weave every file into its `-woven.tex` copy, point the include commands at the copies, and compile the main file. |
| `C-c , T`             | Tangles every file; blocks from several files that share a target go into one file.      |

Include commands inside comments and files that do not exist are skipped.
Set `latex-babel-project-lookup` to nil to keep every file on its own.

## Editing a block with `C-c '`

`C-c '` inside a block opens its code in a separate buffer that uses the language's own major mode, such as `python-mode` or `ess-r-mode`.
Indentation, completion and highlighting then work as in a normal source file.
Think of it as a workbench beside the bookshelf: you take one recipe card down, work on it with the right tools, and put it back in the same slot.

| Key in the edit buffer | Effect                                              |
|------------------------|-----------------------------------------------------|
| `C-c '`                | copy the code back and close the edit buffer        |
| `C-c C-k`              | close the edit buffer and discard the changes       |
| `C-x C-s`              | copy the code back and save the document            |

The indentation of the block is removed in the edit buffer and put back afterward.
A second `C-c '` on the same block returns to the same edit buffer.
`latex-babel-edit-window-setup` chooses between another window (the default) and the current window.

## Inline code

Inline code puts a computed value in the middle of a sentence, like Org's `src_python{...}`.

```latex
The mean is \lbinline{python}{return round(sum([1, 2, 4]) / 3, 2)}.
```

`C-c C-c` on the call (or `C-c , i` for every call) writes the value right after it.

```latex
The mean is \lbinline{python}{return round(sum([1, 2, 4]) / 3, 2)}\lbresult{2.33}.
```

`latex-babel.sty` makes `\lbinline` print nothing and `\lbresult` print its argument, so the reader sees "The mean is 2.33."
Header arguments go in an optional first argument, as in `\lbinline[:session py :results raw]{python}{...}`.
Values are escaped for LaTeX (`%` becomes `\%`) unless `:results raw` or `:results latex` is given, and `:results silent` writes nothing.
Inline Python without a session needs `return`, because ob-python reports `None` for a bare expression.
LaTeX reads the code as a macro argument, so avoid `%` in inline code.
`C-c , b` and weaving with evaluation also run the inline calls, except those with `:eval never-export` or `no-export`.
`\lbcall{name(args)}` runs a named block inline; see [Calling a block again with `%#+CALL:`](#calling-a-block-again-with-call).

## Jupyter kernels

[emacs-jupyter](https://github.com/emacs-jupyter/jupyter) runs code on any Jupyter kernel, which covers languages that have no org-babel backend of their own.
Its backend only works inside an Org buffer and returns its results as Org text, so latex-babel treats it specially.

1. Name the kernel with a `:lang` header, and keep the language that minted should typeset on the `\begin` line.

   ```latex
   %#+name: bragg
   %#+header: :lang jupyter-python :session py :results output :exports both
   \begin{minted}{python}
   import math
   print(f"d = {1.0332 / (2 * math.sin(math.radians(12.5))):.3f}")
   \end{minted}
   ```

   The generic form works too: `%#+header: :lang jupyter :kernel ir :session r1` above `\begin{minted}{r}`.
2. `C-c C-c` copies the block into a hidden Org buffer, runs it there with `:async no`, and takes the Org text that emacs-jupyter writes under `#+RESULTS:`.
3. That text goes into a minted `org` block under `%#+RESULTS:`.

   ```latex
   %#+RESULTS: bragg
   \begin{minted}{org}
   : d = 2.387
   \end{minted}
   ```

The results block is never mistaken for a source block, because a `\begin` line right under `%#+RESULTS:` always holds results.
`:var` values, noweb references and `:session` work as for other languages; Jupyter needs `:session`.

Things to know:

- Load emacs-jupyter first, for example with `(org-babel-do-load-languages 'org-babel-load-languages '((jupyter . t)))`, so that the `jupyter-LANG` functions exist.
- The results are Org text, not LaTeX. Images appear as `[[file:...]]` links in the minted block, not as figures, and tables appear as Org tables.
- minted needs a Pygments version with the `org` lexer; check with `pygmentize -L lexers | grep org`. Or set `latex-babel-org-results-environment` to `("verbatim" . nil)`.
- Any block can ask for the same treatment with `:results org`, and `latex-babel-org-buffer-languages` lists the languages that run in the hidden Org buffer.
- Inline `\lbinline` calls to Jupyter kernels are not supported, because the value would arrive as Org text.

### Troubleshooting the zmq module

emacs-jupyter talks to kernels through [emacs-zmq](https://github.com/nnicandro/emacs-zmq), a compiled Emacs module (`emacs-zmq.dylib` on macOS, `emacs-zmq.so` on Linux).
When that module is broken, `C-c C-c` on a Jupyter block fails before latex-babel sees any result.
These problems are in the emacs-zmq build, not in latex-babel.

**Symptom: `symbol not found in flat namespace '__ZTTNSt7__cxx11...'` (macOS).**
The module was built with GCC against GCC's C++ library (libstdc++), but Emacs on macOS loads Apple's libc++.
This happens when GCC (from MacPorts or Homebrew) comes before Apple's compilers on `PATH`, or when `CFLAGS`, `LDFLAGS` or `pkg-config` point at MacPorts.
emacs-zmq's `configure` then cannot find a usable system libzmq, clones and builds its own copy with GCC, and links it in statically.
Check the module with these commands; a good build links to a system `libzmq` and has no `cxx11` symbols.

```bash
otool -L emacs-zmq.dylib
nm -u emacs-zmq.dylib | grep -c cxx11
```

**Fix: rebuild against Homebrew zeromq with Apple clang.**
Run this in the emacs-zmq source directory (for straight.el, `straight/repos/emacs-zmq`), in a shell with MacPorts and GCC removed from the environment.

```bash
brew install zeromq pkg-config autoconf automake libtool
cd /path/to/emacs-zmq
make -C src distclean || true
rm -rf src/libzmq src/.libs emacs-zmq.dylib
env -i HOME="$HOME" PATH=/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin \
    CC=clang CXX=clang++ \
    PKG_CONFIG=/opt/homebrew/bin/pkg-config \
    PKG_CONFIG_PATH=/opt/homebrew/opt/zeromq/lib/pkgconfig \
    CPPFLAGS=-I/opt/homebrew/opt/zeromq/include \
    LDFLAGS=-L/opt/homebrew/opt/zeromq/lib \
    make EMACS=/path/to/your/emacs
```

Set `EMACS` to the Emacs you actually run, because `zmq.elc` is byte-compiled by it.
Afterwards `otool -L emacs-zmq.dylib` should list `/opt/homebrew/opt/zeromq/lib/libzmq.5.dylib`.
Test the module before you restart your main Emacs:

```bash
/path/to/your/emacs -Q --batch -L /path/to/emacs-zmq \
    --eval '(progn (require (quote zmq)) (zmq-load) (message "%s" (zmq-version)))'
```

**Why the old error can come back.**
Rebuild the whole source tree, as above, rather than copying in one good `emacs-zmq.dylib`.
With straight.el, the build directory links `src/.libs/emacs-zmq.dylib` back to the repository, and when the module is missing, `zmq-load` offers to run `make` there.
If an old GCC build is still in `src/.libs`, that `make` copies it over your good module.
Any change in `straight/repos/emacs-zmq`, even a backup file left there, also makes straight.el rebuild the package at the next start, which removes the module from the build directory and triggers the same prompt.
Keep backups outside the repository, and answer `y` to the build prompt only when `src/.libs` holds a good build.

**Symptom: `Loading of 'zmq-core' failed`.**
The module sets itself up only once per Emacs process.
If `zmq.el` is reloaded after that, for example by a straight.el rebuild inside the running Emacs, its stub functions replace the real ones and the module will not set itself up again.
Only a new Emacs process clears this, so stop the daemon completely (`M-x kill-emacs`, or `emacsclient -s NAME --eval '(kill-emacs)'`) and start it again; closing the frame is not enough.

**Leaving the debugger.**
Press `q` only in the `*Backtrace*` buffer.
A `q` typed into a source buffer that you then save (for example a built-in file such as `compile.el` that the backtrace opened) can break Emacs at the next start, and `load-prefer-newer` makes Emacs load that edited source instead of its `.elc`.

## Polymode (optional)

With [polymode](https://github.com/polymode/polymode) installed, `poly-latex-babel-mode` shows the code of each `minted`, `lbsrc` and `lstlisting[language=...]` block in its own language mode inside the LaTeX buffer.

```elisp
(require 'latex-babel-polymode)
(add-hook 'poly-latex-babel-mode-hook #'latex-babel-mode)
;; Then M-x poly-latex-babel-mode, or for every .tex file:
;; (add-to-list 'auto-mode-alist '("\\.tex\\'" . poly-latex-babel-mode))
```

latex-babel does not depend on polymode; `C-c '` gives the same tools in a separate buffer.

## Tests

```sh
make test       # ERT suite
make compile    # byte-compile with warnings as errors
make checkdoc   # fails on any checkdoc warning
make deps       # install package-lint, polymode and ESS into .deps
make lint       # package-lint (run make deps once first)
make where-ess  # show where ESS, AUCTeX, polymode and package-lint were found
make spell      # codespell on the code, tests and documentation
make texi info  # rebuild the Info manual from this README
```

GitHub Actions runs the same steps on Emacs 29.4, 30.2, 31.1 and the development snapshot, and once more with the newest Org from GNU ELPA.
To test against another Org on your own machine, pass its folder, as in `make test ORG_DIR=/path/to/org/lisp`.

The polymode test and the polymode file's compile step run only when polymode is found; override with `make test POLYMODE_DIR=/path/to/polymode`.

The changes in each version are in `CHANGELOG.md`.
The MELPA recipe that will be submitted is in `melpa/latex-babel`.
It leaves out `latex-babel-polymode.el`, because MELPA requires every dependency to be declared and latex-babel does not depend on polymode.

## Code layout

The package is split by job, like the stations of a kitchen.
One file finds the blocks, one runs them, one writes the results, and so on.
Each file requires only files that come before it in this table, so the load order goes one way.

| File | What it does |
|:-----|:-------------|
| `latex-babel-project.el` | Options, the main file of a document of several files, and the per-command lookup cache |
| `latex-babel-parse.el` | Finds blocks, header lines and results; merges header arguments; removes indentation |
| `latex-babel-results.el` | Turns values into LaTeX (tables, lists, raw text, figures) and writes them under `%#+RESULTS:` |
| `latex-babel-call.el` | Reads `%#+CALL:` lines and walks over blocks and calls together |
| `latex-babel-inline.el` | Reads `\lbinline` and `\lbcall` in prose |
| `latex-babel-async.el` | Runs `:async` blocks in a child Emacs |
| `latex-babel-noweb.el` | Expands `<<name>>` references |
| `latex-babel-lob.el` | The Library of Babel |
| `latex-babel-ref.el` | Resolves `:var` references to blocks, tables and results |
| `latex-babel-cache.el` | Hashes for `:cache yes` |
| `latex-babel-exec.el` | Runs blocks through org-babel backends; `latex-babel-evaluate` is the one entry point for every kind of run |
| `latex-babel-session.el` | Session commands |
| `latex-babel-tangle.el` | Tangling and detangling |
| `latex-babel-weave.el` | The woven file, latexmk and AUCTeX |
| `latex-babel-edit.el` | The `C-c '` edit buffer |
| `latex-babel-tools.el` | Navigation, checks, completion and templates |
| `latex-babel.el` | The minor mode and its keys |
| `latex-babel-polymode.el` | Optional polymode support |

Each test file in `test/` covers one source file or feature, and `test/latex-babel-helpers-test.el` tests the small helper functions on their own.

## Update history

| Version | Changes | Date |
|:--------|:--------|:-----|
| Unreleased | Readability refactor with no change in behavior. Seven long functions (parsing a block, weaving, formatting results, the edit buffer and `:async` runs) were split into small, documented helpers, with 13 new tests for them in test/latex-babel-helpers-test.el (208 tests). `latex-babel.sty` is dual-licensed under GPL-3.0-or-later or LPPL-1.3c. New GIFs of `:var`, tangling and `:async`. New "Related packages" section. | 2026-12-20 |
| 0.12.0 | Phase 10, nine more org-babel features: `:file-mode`; `:results drawer` and `:file-desc`; running the blocks of one section (`C-c , s`); going to, marking and splitting blocks (`C-c , g`, `h`, `d`); block info and a header check (`C-c , I`, `C`); the Library of Babel; header-argument completion and a block template (`C-c , j`, `<`); a jump from tangled code back to the document; and `:comments org`. `:async yes` runs a block in a second Emacs and writes its results when it is done, while blocks with a `:session` still run in your Emacs; `C-c , K` stops running blocks. Fixes from the second maintainability review: buffer, section and project runs skip blocks with no language; a failed or cancelled `:async` run restores the old results; a `%#+CALL:` line on a `:cache yes` block keeps its own hash and does not rerun; sessions start in the folder where their blocks run; every kind of run goes through one function, `latex-babel-evaluate`; session commands moved to the new latex-babel-session.el; tests follow the source files. New Info manual (`C-h i m latex-babel`). 195 tests. | 2026-12-16 |
| 0.11.0 | Phase 9: `:wrap` picks the results environment per block. `:post` passes results through another named block with `*this*`. `:results append` and `prepend` keep earlier results. `%#+CALL:` lines run a named block with new arguments, and `\lbcall{name(args)}` does the same inline. 157 tests. | 2026-12-15 |
| 0.10.0 | Maintainability pass. Fixes: inline calls now run from top to bottom, and `:eval never` set in `%#+PROPERTY` or on an inline call no longer stops `latex-babel-execute-buffer`. Detangle and the edit buffer now keep the indentation of a block whose first line is indented more than the rest. One `:eval` check, one header-argument merge, one marker-based block walker, one indentation rule and shared regexps replace duplicated code. The load order between files goes one way, and names shared across files are public. A per-command cache makes multi-file documents about 2.5 times faster. The package byte-compiles again on Emacs 30 and later, so CI passes on every Emacs version it tests. 134 tests. | 2026-12-15 |
| 0.9.0 | Jupyter kernels through emacs-jupyter: `jupyter` and `jupyter-LANG` blocks run synchronously in a hidden Org buffer, and their Org text results go into a minted `org` block. New `:results org`. GIF of the Jupyter workflow. 125 tests. | 2026-12-14 |
| 0.8.0 | Documents split over several files: `%!TEX root` and `TeX-master`, `:var` and noweb across files, inherited `%#+PROPERTY` lines, project weave, run and tangle commands. Screenshots, GIFs and straight.el install examples in the README. 119 tests. | 2026-12-14 |
| 0.7.0 | Release preparation: GitHub Actions CI on Emacs 29.4 to the snapshot, package-lint, `latex-babel-copy-sty`, CHANGELOG, LICENSE and the MELPA recipe. | 2026-12-14 |
| 0.6.0 | `C-c '` edit buffer, inline code with `\lbinline`, optional polymode support. | 2026-12-14 |
| 0.5.0 | Weaving to `-woven.tex`, latexmk and AUCTeX integration. | 2026-12-14 |
| 0.4.0 | Noweb references, tangling and detangling. | 2026-12-14 |
| 0.3.0 | `:cache yes` and sessions for Python, R and shell. | 2026-12-14 |
| 0.2.0 | Tables, lists, raw LaTeX and figures as results, `:var` and file-wide header arguments. | 2026-12-14 |
| 0.1.0 | Parser, execution through org-babel backends, `C-c C-c` and the minor mode. | 2026-12-14 |

`CHANGELOG.md` has the same history in more detail.

## Related packages

Other Emacs Lisp packages from MooersLab for writing in LaTeX are listed below.

- [latex-structure](https://github.com/MooersLab/latex-structure) brings more org-mode features to LaTeX in Emacs.
- [latex-speed-commands-el](https://github.com/MooersLab/latex-speed-commands-el) is an analog of org-mode speed commands for LaTeX.
- [latex-index-pulldown-el](https://github.com/MooersLab/latex-index-pulldown-el) offers a pulldown of index keys in LaTeX documents.
- [latex-tempo](https://github.com/MooersLab/latex-tempo) inserts LaTeX templates in the style of org-tempo, such as `<f` and TAB for a figure.
- [latex-fold-subsection-el](https://github.com/MooersLab/latex-fold-subsection-el) folds nested sections in LaTeX.
- [beamer-section-fold](https://github.com/MooersLab/beamer-section-fold) folds the sections of beamer slides.
- [beamer-slides-el](https://github.com/MooersLab/beamer-slides-el) assembles beamer slideshows.
- [latex-parser-skill-el](https://github.com/MooersLab/latex-parser-skill-el) parses prose into subsections of a LaTeX document with a Claude skill.
- [restore-latex-backslashes-el](https://github.com/MooersLab/restore-latex-backslashes-el) restores lost backslashes in LaTeX buffers and files.
- [extract-index-el](https://github.com/MooersLab/extract-index-el), [extract-list-el](https://github.com/MooersLab/extract-list-el) and [extract-word-el](https://github.com/MooersLab/extract-word-el) pull index keys, lists, or a search term with its context out of many LaTeX files.
- [expand-contractions-el](https://github.com/MooersLab/expand-contractions-el) expands English contractions in a buffer or in files.
- [grammar-card-el](https://github.com/MooersLab/grammar-card-el) shows grammar suggestions from LanguageTool in pop-up cards.

## License

- **Code.** The Emacs Lisp files and the tests are licensed under the [GNU General Public License, version 3 or later](LICENSE).
- **Style file.** `latex-babel.sty` is dual-licensed, so you may use it under the GNU General Public License, version 3 or later, or under the [LaTeX Project Public License, version 1.3c](https://www.latex-project.org/lppl/lppl-1-3c/) or later (SPDX `GPL-3.0-or-later OR LPPL-1.3c`). The GPL matches the Emacs Lisp code it ships with, and the LPPL is the usual license on CTAN, so the file can also be distributed with TeX Live and MiKTeX.
- **Images.** The screenshots and animations in `images/` are licensed under the [Creative Commons Attribution 4.0 International License](images/LICENSE) (CC BY 4.0).

Copyright (C) 2026 Blaine Mooers.

## Funding

- NIH: R01 CA242845, R01 AI088011
- NIH: P30 CA225520 (PI: R. Mannel); P30GM145423 (PI: A. West)

**Questions?** Open an issue on [GitHub](https://github.com/MooersLab/latex-babel-el/issues).
