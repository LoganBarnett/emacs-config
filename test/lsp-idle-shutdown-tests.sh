#!/usr/bin/env bash
# ERT test suite for lsp-idle-shutdown.el.
#
# The tests drive lsp-mode for real, so they need an Emacs that has it: the
# Nix-built one from `just build` (./result/bin/emacs) by default, or set
# EMACS=/path/to/emacs.  The library itself loads from lisp/ in the working
# tree, ahead of any copy in the build.

set -o errexit -o nounset -o pipefail

SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
PROJECT_DIR="$( cd "$SCRIPT_DIR/.." && pwd )"
EMACS="${EMACS:-${PROJECT_DIR}/result/bin/emacs}"

if [ ! -x "$EMACS" ]; then
  echo "Error: Emacs not found at: $EMACS"
  echo "Run 'just build' first, or set EMACS=/path/to/emacs."
  exit 1
fi

TMPDIR=$(mktemp --directory)
trap 'rm --recursive --force "$TMPDIR"' EXIT

echo "Running lsp-idle-shutdown ERT tests..."
echo "Emacs: $EMACS"
echo ""

# HOME in a scratch directory keeps the run from touching the real one, and
# EMACSLOADPATH="" makes the Nix wrapper build the load path from the store
# alone.  Batch start-up skips `package-activate-all', which an interactive
# one runs before the init file; without the package autoloads lsp-mode's
# configure hook calls a void `lsp-modeline-workspace-status-mode' and its
# initialize callback aborts before `lsp-after-initialize-hook'.
EMACSLOADPATH="" HOME="$TMPDIR" "$EMACS" --batch --no-init-file \
  --eval '(package-activate-all)' \
  --directory "${PROJECT_DIR}/lisp" \
  --load ert \
  --load "${SCRIPT_DIR}/lsp-idle-shutdown-tests.el" \
  --funcall ert-run-tests-batch-and-exit
