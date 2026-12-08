#!/usr/bin/env bash
# One-off: download the 64 Notionists faces (CC0, Zoish) bundled with earshot.
# Seeds are neutral (earshot-00 … earshot-63): no person's name ever goes to the API.
set -euo pipefail
dest="$(cd "$(dirname "$0")/.." && pwd)/earshot/assets/avatars"
mkdir -p "$dest"
for i in $(seq -w 0 63); do
  curl -sf -o "$dest/$i.svg" "https://api.dicebear.com/9.x/notionists/svg?seed=earshot-$i&backgroundColor=transparent"
done
echo "fetched $(ls "$dest"/*.svg | wc -l | tr -d ' ') faces into $dest"
