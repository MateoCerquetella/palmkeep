#!/usr/bin/env bash
# Rebuilds Palmkeep/Resources/Textures/city_skyline.jpg: Neon City's horizon band.
# Source: Poly Haven "Shanghai Bund" by Greg Zaal (CC0), the tonemapped 8192x4096 JPG.
# Cuts out the Pudong skyline, keeps what's lit (by brightness, so saturated neon stays), lays it
# over the city's night violet with the top edge fading into the sky, and tiles it twice, the
# second mirrored, so it wraps round seamlessly (8192 wide, each copy half the horizon). Needs
# ImageMagick 7.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
curl -sSL -o "$work/src.jpg" "https://dl.polyhaven.org/file/ph-assets/HDRIs/extra/Tonemapped%20JPG/shanghai_bund.jpg"
W=3712; H=655
magick "$work/src.jpg" -crop ${W}x690+2893+1380 +repage -crop ${W}x${H}+0+0 +repage "$work/crop.png"
magick "$work/crop.png" -modulate 100,145,100 "$work/sat.png"
magick "$work/crop.png" -colorspace HSB -channel B -separate +channel -level 40%,72% "$work/mask.png"
magick -size ${W}x170 gradient:black-white "$work/top.png"
magick -size ${W}x$((H - 170)) xc:white "$work/rest.png"
magick "$work/top.png" "$work/rest.png" -append "$work/fade.png"
magick "$work/mask.png" "$work/fade.png" -compose multiply -composite "$work/mask2.png"
magick -size ${W}x${H} gradient:"rgb(19,9,43)-rgb(70,14,72)" "$work/bg.png"
magick "$work/bg.png" "$work/sat.png" "$work/mask2.png" -compose over -composite -resize 4096x "$work/tile.png"
magick "$work/tile.png" -flop "$work/mirror.png"
magick "$work/tile.png" "$work/mirror.png" +append -quality 88 \
    Palmkeep/Resources/Textures/city_skyline.jpg
echo "wrote Palmkeep/Resources/Textures/city_skyline.jpg"
