#!/bin/sh
# Downloads Palmkeep's music loops (CC0, OpenGameArt; see CREDITS.md) and encodes them to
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
curl -sSfA "$UA" -O "$BASE/neon_hyperdrive.mp3"
curl -sSfA "$UA" -O "$BASE/ruskerdax_-_open_warfare.mp3"
curl -sSfA "$UA" -O "$BASE/net_infiltration_loop.mp3"
curl -sSfA "$UA" -O "$BASE/corrupt_data_stream.mp3"
curl -sSfA "$UA" -o the_rush.mp3 "$BASE/The%20Rush_2.mp3"

# Tracks that aren't cut as loops get the silence trimmed off both ends (a 4th argument, "trim"),
# so they don't stall at the seam.
TRIM="silenceremove=start_periods=1:start_threshold=-55dB,areverse,silenceremove=start_periods=1:start_threshold=-55dB,areverse,"
enc() { # source, gain dB, name[, trim]
    ffmpeg -nostdin -y -v error -i "$1" -af "${4:+$TRIM}volume=$2dB,alimiter=limit=0.89:level=false" \
        -ar 44100 -ac 2 -c:a aac -b:a 192k -movflags +faststart "$OUT/$3.m4a"
    echo "$3.m4a"
}
enc electric_city_-_part_1_loop.flac 7.5 music_menu        # Electric City, part 1 (relaxed)
enc electric_city_-_part_2_loop.flac -2.3 music_battle     # Electric City, part 2 (combat)
enc Cyber_runer_files/cyber_runner.wav 0 music_overtime    # Cyber Runner
enc corrupt_data_stream.mp3 5.7 music_menu2 trim                 # Corrupt Data Stream
enc neon_hyperdrive.mp3 0.9 music_battle2 trim                   # Neon Hyperdrive
enc ruskerdax_-_open_warfare.mp3 0.7 music_battle3 trim          # Open Warfare
enc net_infiltration_loop.mp3 1.8 music_battle4 trim             # Net Infiltration (loop)
enc the_rush.mp3 3.6 music_overtime2 trim                        # The Rush
rm -rf "$TMP"
