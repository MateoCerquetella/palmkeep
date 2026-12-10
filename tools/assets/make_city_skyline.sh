#!/usr/bin/env bash
# Rebuilds Palmkeep/Resources/Textures/city_skyline.jpg: Neon City's horizon band.
# Source: Poly Haven "Shanghai Bund" by Greg Zaal (CC0), the 16k HDR (380 MB; pass a local copy as
# $1 to skip the download). Cuts out the Pudong skyline (about 160 degrees of the real view, which
# the game wraps once round the whole horizon, so it stands twice life size), tone-maps it for
# night (Reinhard, exposure 0.25), keeps what's lit (by brightness, so saturated neon stays) over
# the city's night violet with the top fading into the sky, and cross-fades its two ends so the
# seam behind you doesn't show. Needs ImageMagick 7 with HDRI.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
src=${1:-}
if [[ -z $src ]]; then
    src="$work/src.hdr"
    curl -sSL -o "$src" "https://dl.polyhaven.org/file/ph-assets/HDRIs/hdr/16k%2B/shanghai_bund_16k.hdr"
fi
W=7150; H=1310; FADE=160
magick "$src" -crop $((W + FADE))x${H}+5970+2760 +repage -evaluate multiply 0.25 \
    \( +clone -evaluate add 100% \) -compose Divide_Src -composite \
    -set colorspace RGB -colorspace sRGB -modulate 100,130,100 -depth 16 "$work/tm.png"
magick "$work/tm.png" -colorspace HSB -channel B -separate +channel -level 28%,55% "$work/mask.png"
magick -size $((W + FADE))x220 gradient:black-white "$work/top.png"
magick -size $((W + FADE))x$((H - 220)) xc:white "$work/rest.png"
magick "$work/top.png" "$work/rest.png" -append "$work/fade.png"
magick "$work/mask.png" "$work/fade.png" -compose multiply -composite "$work/mask2.png"
magick -size $((W + FADE))x${H} gradient:"rgb(19,9,43)-rgb(62,12,66)" "$work/bg.png"
magick "$work/bg.png" "$work/tm.png" "$work/mask2.png" -compose over -composite "$work/graded.png"
# The strip wraps: its last FADE px (which carry on from its end) blend into its first FADE px.
magick "$work/graded.png" -crop ${FADE}x${H}+${W}+0 +repage "$work/tail.png"
magick "$work/graded.png" -crop ${FADE}x${H}+0+0 +repage "$work/head.png"
magick -size ${H}x${FADE} gradient:white-black -rotate 90 "$work/ramp.png"
magick "$work/tail.png" "$work/head.png" "$work/ramp.png" -composite "$work/seam.png"
magick "$work/graded.png" -crop ${W}x${H}+0+0 +repage "$work/seam.png" -geometry +0+0 -composite \
    -quality 88 -sampling-factor 4:2:0 Palmkeep/Resources/Textures/city_skyline.jpg
echo "wrote Palmkeep/Resources/Textures/city_skyline.jpg (${W}x${H})"
