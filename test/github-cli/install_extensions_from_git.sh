#!/bin/bash

set -e

# Optional: Import test library
source dev-container-features-test-lib

extensions_root="${XDG_DATA_HOME:-"${HOME}/.local/share"}/gh/extensions"

check "gh-version" gh --version

check "gh-extension-git-clone-installed" test -f "${extensions_root}/gh-branch/.git/config"
check "gh-extension-runnable" gh branch --help

# Report result
reportResults
