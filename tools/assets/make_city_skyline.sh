#!/usr/bin/env bash
# Rebuilds Palmkeep/Resources/Textures/city_skyline.jpg: Neon City's horizon band.
# Source: Poly Haven "Shanghai Bund" by Greg Zaal (CC0), the 16k HDR (380 MB; pass a local copy as
# $1 to skip the download). Cuts out the Pudong skyline (175 degrees of the real view, between the
# trees), tone-maps it for night (Reinhard, exposure 0.25) and keeps what's lit (by brightness, so
# saturated neon stays) over the city's night violet, the top fading into the sky. The strip
# covers about 263 degrees of the game's horizon, one and a half times life size; the rest, behind
# you, is its two ends mirrored (so both joins are seamless) meeting in a cross-fade. 8192 wide.
# Needs ImageMagick 7 with HDRI.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
src=${1:-}
if [[ -z $src ]]; then
    src="$work/src.hdr"
    curl -sSL -o "$src" "https://dl.polyhaven.org/file/ph-assets/HDRIs/hdr/16k%2B/shanghai_bund_16k.hdr"
fi
W=7980; H=1310; HALF=1571; FADE=200; OUT=8192
magick "$src" -crop ${W}x${H}+5300+2760 +repage -evaluate multiply 0.25 \
    \( +clone -evaluate add 100% \) -compose Divide_Src -composite \
    -set colorspace RGB -colorspace sRGB -modulate 100,130,100 -depth 16 "$work/tm.png"
magick "$work/tm.png" -colorspace HSB -channel B -separate +channel -level 28%,55% "$work/mask.png"
magick -size ${W}x220 gradient:black-white "$work/top.png"
magick -size ${W}x$((H - 220)) xc:white "$work/rest.png"
magick "$work/top.png" "$work/rest.png" -append "$work/fade.png"
magick "$work/mask.png" "$work/fade.png" -compose multiply -composite "$work/mask2.png"
magick -size ${W}x${H} gradient:"rgb(19,9,43)-rgb(62,12,66)" "$work/bg.png"
magick "$work/bg.png" "$work/tm.png" "$work/mask2.png" -compose over -composite "$work/strip.png"
# Behind you: the strip's right end mirrored (carrying on from its end), then its left end
# mirrored (running back into its start), the two cross-faded where they meet.
magick "$work/strip.png" -crop ${HALF}x${H}+$((W - HALF))+0 +repage -flop "$work/right.png"
magick "$work/strip.png" -crop ${HALF}x${H}+0+0 +repage -flop "$work/left.png"
magick "$work/right.png" -crop ${FADE}x${H}+$((HALF - FADE))+0 +repage "$work/a.png"
magick "$work/left.png" -crop ${FADE}x${H}+0+0 +repage "$work/b.png"
magick -size ${H}x${FADE} gradient:white-black -rotate 90 "$work/ramp.png"
magick "$work/a.png" "$work/b.png" "$work/ramp.png" -composite "$work/blend.png"
magick "$work/right.png" -crop $((HALF - FADE))x${H}+0+0 +repage "$work/r2.png"
magick "$work/left.png" -crop $((HALF - FADE))x${H}+${FADE}+0 +repage "$work/l2.png"
magick "$work/strip.png" "$work/r2.png" "$work/blend.png" "$work/l2.png" +append -resize ${OUT}x \
    -quality 88 -sampling-factor 4:2:0 Palmkeep/Resources/Textures/city_skyline.jpg
magick identify -format "wrote Palmkeep/Resources/Textures/city_skyline.jpg (%wx%h)\n" Palmkeep/Resources/Textures/city_skyline.jpg
