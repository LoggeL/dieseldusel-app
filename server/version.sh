#!/bin/sh
# Hängt an Skripte und Stile eine Prüfsumme an. Ein Cache vor dem Server
# (z. B. Cloudflare) kann nach einem Update dann keinen alten Stand liefern.
set -eu
cd "$1"
stamp() { # Datei, in der die Adresse steht; Adresse
  sum=$(sha256sum "$2" | cut -c1-12)
  sed -i "s|\"$2\"|\"$2?v=$sum\"|" "$1"
  grep -q "\"$2?v=$sum\"" "$1"
}
stamp flutter_bootstrap.js main.dart.js
stamp index.html flutter_bootstrap.js
stamp index.html start.css
