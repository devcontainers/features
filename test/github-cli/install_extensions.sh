#!/bin/bash

set -e

source dev-container-features-test-lib

check "gh-version" gh --version
check "gh-extension-runnable-with-default-options" gh branch --help

reportResults
