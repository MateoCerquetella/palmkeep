#!/bin/sh
# Downloads Palmkeep's three music loops (CC0, OpenGameArt; see CREDITS.md) and encodes them to
# Palmkeep/Resources/Sounds/music_*.m4a: AAC 192 kbps stereo, levelled to the old mix
# (menu about -16 LUFS, battle -13, overtime -12) with a static gain so the loop seams stay clean.
# Needs curl, unzip and ffmpeg.
set -eu
OUT="$(cd "$(dirname "$0")/.." && pwd)/Palmkeep/Resources/Sounds"
TMP="$(mktemp -d)"
UA="Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/130 Safari/537.36"
BASE=https://opengameart.org/sites/default/files
cd "$TMP"
curl -sSfA "$UA" -O "$BASE/electric_city_-_part_1_loop.flac"
curl -sSfA "$UA" -O "$BASE/electric_city_-_part_2_loop.flac"
curl -sSfA "$UA" -O "$BASE/cyber_runer_files.zip"
unzip -q cyber_runer_files.zip 'Cyber_runer_files/cyber_runner.wav'

enc() { # source, gain dB, name
    ffmpeg -nostdin -y -v error -i "$1" -af "volume=$2dB,alimiter=limit=0.89:level=false" \
        -ar 44100 -ac 2 -c:a aac -b:a 192k -movflags +faststart "$OUT/$3.m4a"
    echo "$3.m4a"
}
enc electric_city_-_part_1_loop.flac 7.5 music_menu        # Electric City, part 1 (relaxed)
enc electric_city_-_part_2_loop.flac -2.3 music_battle     # Electric City, part 2 (combat)
enc Cyber_runer_files/cyber_runner.wav 0 music_overtime    # Cyber Runner
rm -rf "$TMP"
