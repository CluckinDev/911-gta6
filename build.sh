#!/bin/sh
# Compiles the native module and puts the release archives in dist/.
set -eu
cd "$(dirname "$0")"
${CC:-cc} -shared -fPIC -O2 -s -Wall -Wextra -fvisibility=hidden police_911/src/script_pack.c -o police_911/libpolice_911.so -lpthread
rm -rf dist
mkdir -p dist/pengvin
cp -r police_911 dist/pengvin/
cp README.md LICENSE dist/pengvin/police_911/
if [ -d licenses ]; then cp -r licenses dist/pengvin/police_911/; fi
(cd dist/pengvin && zip -qrX ../911-1.5.1-pengvin.zip police_911)
mkdir -p dist/vise/scripts/police_911
cp -r police_911/scripts/. dist/vise/scripts/
cp README.md LICENSE dist/vise/scripts/police_911/
if [ -d licenses ]; then cp -r licenses dist/vise/scripts/police_911/; fi
(cd dist/vise && zip -qrX ../911-1.5.1-vise-scripts.zip scripts)
rm -rf dist/pengvin dist/vise
