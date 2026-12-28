#!/bin/sh
set -e
VERSION="${VERSION:-latest}"
npm install -g "@viktosou/bloodkit@${VERSION}"
