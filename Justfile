# Justfile for emacs-config

# Default recipe - show available commands
default:
  @just --list

# Test that Emacs can start successfully with our configuration
test-startup:
  @echo "Testing Emacs startup..."
  ./test-startup.sh basic

# Test startup with verbose output
test-startup-verbose:
  @echo "Testing Emacs startup with verbose output..."
  ./test-startup.sh verbose

# Test startup and measure time
test-startup-time:
  @echo "Testing Emacs startup time..."
  ./test-startup.sh timing

# Run all startup tests
test-all: test-startup test-startup-time

# Remove test logs and stray byte-compiled files
clean: clean-elc
  rm --force emacs-startup*.log

# Remove byte-compiled files from lisp/.  It shouldn't matter because we now
# have `load-prefer-newer' as `t'.
clean-elc:
  rm --force --verbose lisp/*.elc

# Test a specific org file initialization
test-org-file file:
  @echo "Testing initialization of {{ file }}..."
  emacs --batch \
  --eval "(load \"./lisp/init.el\")" \
  --eval "(condition-case err (init-org-file \"{{ file }}\") (error (message \"[TEST] ERROR loading {{ file }}: %s\" err) (kill-emacs 1)))" \
  --eval "(message \"[TEST] Successfully loaded {{ file }}\")" \
  --eval "(kill-emacs 0)"

# Test minimal startup (structure validation only)
test-minimal:
  ./test-minimal-startup.sh

# Test initialization structure (validates file paths and hook)
test-structure:
  ./test-init-structure.sh

# Build the full Nix Emacs package (runs byte-compilation, org tangling, etc.)
# This is the most comprehensive test of the configuration.
build:
  nix build .#default

# Test that the Nix-built Emacs can actually start without runtime errors.
# Requires `just build` to have run first (./result must exist).
# Catches errors that the structure test cannot: real package loading, macro
# expansion at load time, evil-define-operator forms, etc.
test-nix-startup:
  ./test-nix-startup.sh

# Test that yasnippet has at least one snippet table loaded after startup.
# Requires `just build` (./result must exist).
# Fails if yas-snippet-dirs points to a non-existent location (e.g. a
# dotfiles-relative path not present in the Nix build or test $HOME).
test-yasnippet:
  ./test-yasnippet.sh

# Test that yasnippet TAB expansion works end-to-end on a real snippet.
# Independent of which in-buffer completion popup is configured.
# Requires `just build` (./result must exist).
test-yasnippet-expand:
  ./test-yasnippet-expand.sh

# Test that leader-key bindings (SPC p, SPC o m, …) are registered after a
# full startup.  Requires `just build` (./result must exist).
test-keybindings:
  ./test-keybindings.sh

# Test that the Nix agenda declaration drives org-agenda-files: declared
# directories are walked, exclusions apply, and missing paths warn.  Requires
# `just build` (./result must exist).
test-nix-org-agenda:
  ./test-nix-org-agenda.sh

# Test that C-; on a misspelled word invokes flyspell-correct with suggestions.
# Requires `just build` (./result must exist).
test-flyspell:
  ./test-flyspell.sh

# Test that the LSP setup survives a full startup.  Requires `just build`
# (./result must exist).
test-lsp:
  ./test-lsp.sh

# ERT test suite for lsp-idle-shutdown.el, driving lsp-mode against a
# stand-in server.  Requires `just build` (./result must exist) for an Emacs
# that has lsp-mode.
test-lsp-idle-shutdown:
  ./test/lsp-idle-shutdown-tests.sh

# Test that no wrap prefix is computed in buffers that do not wrap, and that
# the wrap-prefix companion of visual-line-mode follows the mode when toggled.
# Requires `just build` (./result must exist).
test-visual-line:
  ./test-visual-line.sh

# Test that the session is saved on exit without the previous one being
# restored at startup, and that the exit save asks nothing.  Requires
# `just build` (./result must exist).
test-desktop:
  ./test-desktop.sh

# Test that C-c C-c evaluates a babel block and that Enter never does, in
# either evil state and whatever the block contains.  Enter still follows
# links.  Requires `just build` (./result must exist).
test-org-return:
  ./test-org-return.sh

# ERT test suite for org-auto-id.el (standalone, no Nix build needed)
test-org-auto-id:
  ./test/org-auto-id-tests.sh

# Quick test to verify Emacs can start (recommended for CI)
test: test-structure build test-nix-startup test-yasnippet test-yasnippet-expand test-keybindings test-nix-org-agenda test-flyspell test-lsp test-lsp-idle-shutdown test-visual-line test-desktop test-org-return test-org-auto-id
  nix flake check
  @echo "All tests passed!"

# Byte-compile and checkdoc the given Emacs Lisp files: prints every compiler
# warning and every docstring/comment style issue, and exits 1 if there were
# any.  Uses the Nix-built Emacs so package requires resolve, so it needs
# `just build` first.  Example: `just lint-elisp lisp/lsp.el test-lsp.el`.
lint-elisp +files: clean-elc
  ./lint-elisp.sh {{files}}

# Review the working tree against this repo's conventions with review-cli.
# Exit 1 means it found something; exit 2 means it could not run (usually
# `claude` missing from PATH).  Pass flags through, e.g.
# `just review --priors clear`.
review *args:
  rust-template-review-cli {{args}}
