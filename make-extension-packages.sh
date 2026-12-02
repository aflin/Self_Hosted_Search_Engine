#!/bin/bash
#
# Build the browser plugin packages that are uploaded to the stores:
#
#   shse-chrome-<version>.zip    from extension/    (Manifest V3)  -> Chrome Web Store
#   shse-firefox-<version>.zip   from extensionv2/  (Manifest V2)  -> addons.mozilla.org
#
# The version is read from the manifest.json files.  When both packages are
# built, the two manifests must agree.
# To release: set "version" in the manifest(s), commit, then run this.
#
#   ./make-extension-packages.sh            # write the two zips next to this script
#   ./make-extension-packages.sh --chrome   # only the Chrome package
#   ./make-extension-packages.sh --firefox  # only the Firefox package
#   ./make-extension-packages.sh -o DIR     # write them into DIR instead
#
# What goes in a package is exactly the files git tracks in that directory,
# as they are in the working tree.  Editor backups and other stray files are
# therefore left out, and a file that is new must be `git add`ed to be
# included (the script lists anything it left out).

set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
OUT="$HERE"
DO_CHROME=1
DO_FIREFOX=1

while [ $# -gt 0 ]; do
    case "$1" in
        --chrome)  DO_FIREFOX=0; shift ;;
        --firefox) DO_CHROME=0;  shift ;;
        -o) [ $# -ge 2 ] || { echo "error: -o needs a directory" >&2; exit 1; }
            OUT=$2; shift 2 ;;
        -h|--help) sed -n '2,20p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "error: unknown option $1 (try --help)" >&2; exit 1 ;;
    esac
done

[ $DO_CHROME -eq 1 ] || [ $DO_FIREFOX -eq 1 ] || { echo "error: --chrome and --firefox together leave nothing to build; give neither to build both" >&2; exit 1; }

die()  { echo "error: $*" >&2; exit 1; }
warn() { echo "warning: $*" >&2; }

command -v zip >/dev/null || die "zip is not installed"
command -v git >/dev/null || die "git is not installed"
cd "$HERE"
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "$HERE is not a git checkout"
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)

# "version": "0.4.0"  ->  0.4.0
manifest_version() {
    sed -n 's/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$1/manifest.json" | head -1
}

V_CHROME=$(manifest_version extension)
V_FIREFOX=$(manifest_version extensionv2)
[ -n "$V_CHROME" ]  || die "no version found in extension/manifest.json"
[ -n "$V_FIREFOX" ] || die "no version found in extensionv2/manifest.json"
if [ $DO_CHROME -eq 1 ] && [ $DO_FIREFOX -eq 1 ]; then
    [ "$V_CHROME" = "$V_FIREFOX" ] || \
        die "the manifests disagree: extension/ is $V_CHROME, extensionv2/ is $V_FIREFOX
       (to build just one of them, use --chrome or --firefox)"
fi

# the directories being built
DIRS=""
[ $DO_CHROME -eq 1 ]  && DIRS="$DIRS extension"
[ $DO_FIREFOX -eq 1 ] && DIRS="$DIRS extensionv2"

# ---- checks that would otherwise be found out after publishing ----

for d in $DIRS; do
    grep -q '^var shse_fbdebug=false;' "$d/js/shseContentScript.js" || \
        die "$d/js/shseContentScript.js has debugging switched on (shse_fbdebug); set it to false"
done

# The popup and its styles are the same code in both.  The content script and
# the background script are not compared: Chrome's have the route through the
# background script and offscreen.html (see shse_send() in the content script),
# which Firefox does not need.
for f in js/shsePopup.js js/hist.js css/common.css css/results.css shsePopup.html; do
    cmp -s "extension/$f" "extensionv2/$f" || warn "$f differs between extension/ and extensionv2/"
done

for d in $DIRS; do
    if [ -n "$(git status --porcelain -- "$d" | grep -v '^??' || true)" ]; then
        warn "$d/ has changes that are not committed; the package will contain them"
    fi
    left=$(git ls-files --others --exclude-standard -- "$d")
    if [ -n "$left" ]; then
        warn "not tracked by git, so NOT in the package:"
        echo "$left" | sed 's/^/           /' >&2
    fi
done

# ---- build ----

STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT

# package <source dir> <output file>
package() {
    local src=$1 out=$2 stage="$STAGE/$1" f n
    mkdir -p "$stage"

    # the tracked files, as they are in the working tree.  A tracked symlink
    # (css/themes/current -> base) is copied as what it points to, since a
    # store package cannot hold links.
    git ls-files -z -- "$src" | while IFS= read -r -d '' f; do
        [ -e "$f" ] || die "$f is tracked but missing from the working tree"
        mkdir -p "$stage/$(dirname "${f#$src/}")"
        cp -rL "$f" "$stage/${f#$src/}"
    done

    [ -f "$stage/manifest.json" ] || die "$src: no manifest.json"

    rm -f "$out"
    # sorted, and without extra file attributes, so the same input gives the same listing
    (cd "$stage" && find . -type f | sed 's|^\./||' | LC_ALL=C sort | zip -q -X "$out" -@)
    zip -T -q "$out" >/dev/null || die "$out failed its integrity test"

    n=$(unzip -Z1 "$out" | wc -l)
    printf '  %-28s %4d files  %s\n' "$(basename "$out")" "$n" "$(du -h "$out" | cut -f1)"
}

echo "Self Hosted Search Engine plugin"
[ $DO_CHROME -eq 1 ]  && package extension   "$OUT/shse-chrome-$V_CHROME.zip"
[ $DO_FIREFOX -eq 1 ] && package extensionv2 "$OUT/shse-firefox-$V_FIREFOX.zip"

echo
echo "Written to $OUT"
echo
echo "Upload:"
[ $DO_CHROME -eq 1 ]  && echo "  Chrome   shse-chrome-$V_CHROME.zip   https://chrome.google.com/webstore/devconsole"
[ $DO_FIREFOX -eq 1 ] && echo "  Firefox  shse-firefox-$V_FIREFOX.zip  https://addons.mozilla.org/developers/"
if [ $DO_FIREFOX -eq 1 ]; then
    echo
    echo "To try the Firefox package first: about:debugging -> This Firefox ->"
    echo "Load Temporary Add-on, and choose the zip."
fi
exit 0
