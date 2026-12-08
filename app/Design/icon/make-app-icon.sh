#!/bin/sh
# Build the macOS app icon from earshot-glass.svg: the 512 art on a light 824 px plate in a 1024 canvas
# (macOS 26 jails plate-less icons in a gray squircle), rendered by headless Chrome (it draws the glass
# filters), scaled by sips into Earshot/Assets.xcassets/AppIcon.appiconset. Run from anywhere.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
set_dir="$here/../../Earshot/Assets.xcassets/AppIcon.appiconset"
chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

inner=$(sed -e '1{/^<?xml/d;}' -e '1,/<svg /s/<svg xmlns="http:\/\/www.w3.org\/2000\/svg" width="512" height="512"/<svg xmlns="http:\/\/www.w3.org\/2000\/svg" x="164" y="150" width="696" height="696"/' "$here/earshot-glass.svg")
cat >"$here/earshot-app-icon.svg" <<SVG
<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
  <defs>
    <linearGradient id="plate" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#FFFFFF"/><stop offset="1" stop-color="#E9ECF1"/>
    </linearGradient>
  </defs>
  <rect x="100" y="100" width="824" height="824" rx="185" fill="url(#plate)"/>
  <rect x="100.5" y="100.5" width="823" height="823" rx="184.5" fill="none" stroke="#000" stroke-opacity="0.06"/>
  $inner
</svg>
SVG

printf '<html><body style="margin:0;background:transparent"><img src="file://%s" width="1024" height="1024"></body></html>' \
  "$here/earshot-app-icon.svg" >"$work/page.html"
"$chrome" --headless --disable-gpu --allow-file-access-from-files --hide-scrollbars \
  --default-background-color=00000000 --window-size=1024,1024 --screenshot="$work/icon-1024.png" \
  "file://$work/page.html" >/dev/null 2>&1
cp "$work/icon-1024.png" "$here/earshot-app-icon-1024.png"

mkdir -p "$set_dir"
images=""
for size in 16 32 128 256 512; do
  for scale in 1 2; do
    px=$((size * scale)); name="icon_${size}x${size}@${scale}x.png"
    sips -z "$px" "$px" "$work/icon-1024.png" --out "$set_dir/$name" >/dev/null
    images="$images{\"idiom\":\"mac\",\"size\":\"${size}x${size}\",\"scale\":\"${scale}x\",\"filename\":\"$name\"},"
  done
done
printf '{"images":[%s],"info":{"version":1,"author":"xcode"}}\n' "${images%,}" >"$set_dir/Contents.json"
printf '{"info":{"version":1,"author":"xcode"}}\n' >"$set_dir/../Contents.json"
echo "$set_dir"
