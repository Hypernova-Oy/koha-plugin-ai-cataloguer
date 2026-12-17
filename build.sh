#!/bin/bash

# Copyright 2026 Hypernova Oy

set -eu

PM_FILE='Koha/Plugin/Fi/Hypernova/AICataloguer.pm'
PLUGIN_DIR='Koha/Plugin/Fi/Hypernova/AICataloguer'
VERSION=$(git log -1 --pretty=oneline --decorate | grep -Eo "tag: v[0-9.]+" | sed -e "s/tag: v//" | head -1)
if [ -z "$VERSION" ]; then
  VERSION=$(sed -nE "s/^[[:space:]]*version[[:space:]]*=>[[:space:]]*'([^']+)'.*/\1/p" "$PM_FILE" | head -1)
fi
RELEASE_FILE="koha-plugin-ai-cataloguer-${VERSION}.kpz"
echo "Building release package ${RELEASE_FILE}"

if [ ! -f "${PLUGIN_DIR}/manifest.json" ] || [ ! -f "${PLUGIN_DIR}/index.html" ]; then
  echo "Error: frontend bundle is missing. Run 'npm install && npm run build' first." >&2
  exit 1
fi
python3 - "$PLUGIN_DIR" <<'PYCHECK'
import json, os, sys
base = sys.argv[1]
manifest = json.load(open(os.path.join(base, 'manifest.json'), encoding='utf-8'))
entry = manifest.get('index.html')
if not entry or not entry.get('file'):
    sys.exit('Error: manifest.json has no index.html entry')
for rel in [entry['file']] + list(entry.get('css', [])):
    if not os.path.isfile(os.path.join(base, rel)):
        sys.exit('Error: manifest references missing asset: ' + rel)
PYCHECK

rm -f "$RELEASE_FILE"
rm -rf dist
mkdir dist
cp -r Koha dist/.

if command -v zip >/dev/null 2>&1; then
  ( cd dist && zip -rq "../${RELEASE_FILE}" ./Koha )
else
  python3 - "$RELEASE_FILE" <<'PYZIP'
import os, sys, zipfile
out = sys.argv[1]
with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED) as z:
    for root, _dirs, files in os.walk('dist/Koha'):
        for f in files:
            p = os.path.join(root, f)
            z.write(p, os.path.relpath(p, 'dist'))
PYZIP
fi

rm -rf dist
echo "Wrote ${RELEASE_FILE}"
