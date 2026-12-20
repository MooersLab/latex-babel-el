#!/bin/sh
# Build doc/latex-babel.texi from README.md, so that the Info manual and
# the README say the same thing.  Needs pandoc.  Run it from the
# repository root with "make texi"; "make info" then runs makeinfo.
set -e
version=$(sed -n 's/^;; Version: //p' latex-babel.el)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Leave out the title, the badges, the table of contents, the
# screenshots and the update history, because Info cannot show them
# or the manual says them in its own header.  The sections from
# "Related packages" on (related packages, license, funding) are kept.
# Links to other README sections become plain text.
awk '
  /^# latex-babel-el/             { next }
  /^\[!\[/                        { next }
  /^## Table of contents/         { skip = 1; next }
  /^## Screenshots/               { skip = 1; next }
  /^## Example/                   { skip = 0 }
  /^## Update history/            { skip = 1 }
  /^## Related packages/          { skip = 0 }
  /^!\[/                          { next }
  !skip
' README.md | sed -E 's/\[([^]]+)\]\(#[^)]*\)/\1/g' > "$tmp/body.md"

pandoc --from=gfm --to=texinfo --standalone \
       --shift-heading-level-by=-1 --wrap=preserve \
       --metadata title="latex-babel" "$tmp/body.md" -o "$tmp/body.texi"

# Pandoc's header lacks the file name, the version and the entry for
# the Info directory; add them after the first line.
{
  head -n 1 "$tmp/body.texi"
  cat <<HEAD
@setfilename latex-babel.info
@settitle latex-babel $version
@dircategory Emacs
@direntry
* latex-babel: (latex-babel).   Org-babel style literate programming in LaTeX.
@end direntry

@copying
This manual is for latex-babel-el, version $version.  It is made from
the package's README.md by doc/readme-to-texi.sh.

Copyright @copyright{} 2026 Blaine Mooers.  The manual is released
under the GNU General Public License, version 3 or later, like the
package.
@end copying
HEAD
  tail -n +2 "$tmp/body.texi" |
    sed -e "s/^@top latex-babel\$/@top latex-babel $version/" \
        -e 's/^@title latex-babel$/@title latex-babel\n@subtitle Org-babel style literate programming in LaTeX, version '"$version"'\n@author Blaine Mooers\n@page\n@vskip 0pt plus 1filll\n@insertcopying/'
} > doc/latex-babel.texi
echo "Wrote doc/latex-babel.texi for version $version"
