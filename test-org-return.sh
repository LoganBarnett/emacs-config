#!/usr/bin/env bash
# Checks that Enter never evaluates a babel block and that C-c C-c does.
#
# Requires `just build` (./result/bin/emacs).  The bindings under test come
# from the full package set, and `map!' registers nothing in batch mode unless
# `noninteractive' is cleared before the init loads (see below).

set -euo pipefail

SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
EMACS="${EMACS:-${SCRIPT_DIR}/result/bin/emacs}"
LOG="${SCRIPT_DIR}/test-org-return.log"

if [ ! -x "$EMACS" ]; then
  echo "Error: Emacs not found at: $EMACS"
  echo "Run 'just build' first, or set EMACS=/path/to/emacs."
  exit 1
fi

echo "Testing that Enter never evaluates a babel block..."
echo "Emacs: $EMACS"
echo ""

FAKE_HOME=$(mktemp --directory)
trap 'rm --recursive --force "$FAKE_HOME"' EXIT

# EMACSLOADPATH="" makes the Nix wrapper build the load path entirely from the
# store, with nothing inherited from the calling environment.
DEFAULT_EL=$(EMACSLOADPATH="" HOME="$FAKE_HOME" "$EMACS" --batch --quick \
  --eval '(princ (or (locate-library "default") ""))' 2>/dev/null || true)

if [ -z "$DEFAULT_EL" ]; then
  echo "Error: Could not locate default.el in the Nix-built Emacs load path."
  echo "Check that 'nix build .#default' completed successfully."
  exit 1
fi
echo "Found init (default.el): $DEFAULT_EL"
echo ""

# `map!' is a no-op in batch mode, so `noninteractive' is cleared before the
# init loads; otherwise the <return> binding under test is never registered.
# --no-init-file keeps site-start.el (package autoloads); --quick would skip it.
EMACSLOADPATH="" HOME="$FAKE_HOME" timeout 180 "$EMACS" --batch --no-init-file \
  --eval "(setq noninteractive nil)" \
  --load "$DEFAULT_EL" \
  --load "${SCRIPT_DIR}/test-org-return.el" \
  2>&1 | tee "$LOG"
EXIT_CODE=${PIPESTATUS[0]}

echo ""
if [ "$EXIT_CODE" -eq 0 ]; then
  echo "PASS: Enter leaves babel alone and C-c C-c evaluates."
  exit 0
elif [ "$EXIT_CODE" -eq 124 ]; then
  echo "FAIL: test timed out after 180 seconds"
  echo "  Check: $LOG"
  exit 1
else
  echo "FAIL: exit code $EXIT_CODE"
  echo "  Check: $LOG"
  exit 1
fi
