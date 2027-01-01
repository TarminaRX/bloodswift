#!/bin/sh
# Puts `bloodswift` on your PATH, as a link into this checkout: `git pull` updates it.
#   tools/install.sh [PREFIX]   installs PREFIX/bin/bloodswift; default ~/.local
set -eu
here=$(CDPATH='' cd "$(dirname "$0")" && pwd -P)
prefix=${1:-$HOME/.local}
mkdir -p "$prefix/bin"
ln -sfn "$here/bloodswift" "$prefix/bin/bloodswift"
echo "Installed $prefix/bin/bloodswift"
case ":$PATH:" in
  *":$prefix/bin:"*) ;;
  *) printf 'Add it to your PATH, in ~/.zshrc:\n  export PATH="%s/bin:$PATH"\n' "$prefix" ;;
esac
