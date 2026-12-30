#!/bin/sh
set -e
VERSION="${VERSION:-latest}"
npm install -g "bloodvessel@${VERSION}"
bloodvessel --version
