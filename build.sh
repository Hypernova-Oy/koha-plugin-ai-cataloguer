#!/bin/bash

# Copyright 2026 Hypernova Oy

set -eu

PM_FILE='Koha/Plugin/Fi/Hypernova/AICataloguer.pm'
VERSION=$(git log -1 --pretty=oneline --decorate | grep -Eo "tag: v[0-9.]+" | sed -e "s/tag: v//" | head -1)
if [ -z "$VERSION" ]; then
  VERSION=$(sed -nE "s/^[[:space:]]*version[[:space:]]*=>[[:space:]]*'([^']+)'.*/\1/p" "$PM_FILE" | head -1)
fi
RELEASE_FILE="koha-plugin-ai-cataloguer-${VERSION}.kpz"
echo "Building release package ${RELEASE_FILE}"
rm -f "$RELEASE_FILE"
rm -rf dist
mkdir dist
cp -r Koha dist/.
(
  cd dist
  zip -r "../${RELEASE_FILE}" ./Koha
)
rm -rf dist
