#!/bin/bash
# astrofocus.sh - focus meter for a USB-tethered Canon EOS, using 5x zoomed live view
# (a 1:1-pixel 1392x928 crop of the sensor) and gphoto2. Focus the lens by hand while
# this prints a sharpness score for the zoomed area; turn for the highest score.
#
# Usage: astrofocus.sh [-x X -y Y] [-n COUNT] [-o OUTDIR]   meter COUNT times (default: until Ctrl-C)
#        astrofocus.sh -p [-o OUTDIR]                       save an unzoomed frame to pick a star
#   -x, -y  full-frame pixel (of 6960x4640) to center the zoom box on, e.g. a bright star;
#           default frame center. From the -p frame (960x640), multiply by 7.25.
#
# Score: mean squared pixel gradient of the green channel (higher = sharper). One reading
# takes about 5 s. Zoomed frames are kept in OUTDIR so the best can be checked by eye.
#
# Why not motor-driven: with the EF 8-15mm on the R6 Mark III (tested 2026-12-08), any
# "Near" manualfocusdrive step jumps most of the way to close focus, and "Far" step sizes
# were not repeatable between runs, so stepping the motor cannot return to a found focus.
set -u
SENSOR_W=6960; SENSOR_H=4640; BOX_W=1392; BOX_H=928   # EOS R6 Mark III, 5x zoom
X=$((SENSOR_W / 2)); Y=$((SENSOR_H / 2)); COUNT=0; PICK=
OUT=${TMPDIR:-/tmp}/astrofocus.$(date +%Y%m%dT%H%M%S)
while getopts "x:y:n:o:p" opt; do
  case $opt in
    x) X=$OPTARG;; y) Y=$OPTARG;; n) COUNT=$OPTARG;; o) OUT=$OPTARG;; p) PICK=1;;
    *) sed -n '2,12p' "$0"; exit 1;;
  esac
done
mkdir -p "$OUT"

# macOS camera daemons grab the USB device whenever gphoto2 lets go of it
free() { killall -9 ptpcamerad mscamerad-xpc 2>/dev/null; }
gp() { free; gphoto2 "$@" 2>&1 | grep -i error; }
lv_off() { gp --set-config viewfinder=0; }

clamp() { local v=$1; [ "$v" -lt 0 ] && v=0; [ "$v" -gt "$2" ] && v=$2; echo "$v"; }
POS="$(clamp $((X - BOX_W / 2)) $((SENSOR_W - BOX_W))),$(clamp $((Y - BOX_H / 2)) $((SENSOR_H - BOX_H)))"

# sharpness of a JPEG: "<mean squared gradient> <max> <pixels >= 250>", green channel
score() {
  local bmp=$OUT/score.bmp off w
  sips -s format bmp "$1" --out "$bmp" >/dev/null 2>&1 || { echo "0 0 0"; return; }
  off=$(od -An -t u4 -j 10 -N 4 "$bmp" | tr -d ' ')
  w=$(od -An -t d4 -j 18 -N 4 "$bmp" | tr -d ' ')
  tail -c +$((off + 1)) "$bmp" | od -An -v -t u1 | awk -v W="$w" '
    BEGIN { rb = int((W * 3 + 3) / 4) * 4 }
    { for (i = 1; i <= NF; i++) {
        b = n % rb; n++
        if (b >= W * 3 || b % 3 != 1) continue      # BMP is BGR; keep G
        x = int(b / 3); v = $i
        if (x > 0) { d = v - px; e += d * d }
        if (n > rb) { d = v - pr[x]; e += d * d }
        pr[x] = v; px = v; np++
        if (v > mx) mx = v; if (v >= 250) ns++ } }
    END { printf "%.1f %d %d\n", e / np, mx, ns }'
}

if [ -n "$PICK" ]; then
  (cd "$OUT" && gp --set-config viewfinder=1 --wait-event=2s --capture-preview --filename pick.jpg)
  lv_off
  echo "$OUT/thumb_pick.jpg  (960x640; multiply pixel coordinates by 7.25 for -x/-y)"
  exit
fi

trap 'echo; lv_off; echo "best: reading $best, sharpness $peak ($OUT/thumb_$(printf "z%03d.jpg" $best))"; exit' INT TERM
echo "zoom box top-left $POS, frames in $OUT; turn the focus ring for the highest score, Ctrl-C to stop"
best=0; peak=-1
for ((k = 1; COUNT == 0 || k <= COUNT; k++)); do
  f=$(printf 'z%03d.jpg' $k)
  (cd "$OUT" && gp --set-config viewfinder=1 --wait-event=500ms --set-config eoszoom=5 \
     --set-config eoszoomposition="$POS" --wait-event=1500ms --capture-preview --filename "$f")
  read -r sc mx ns <<< "$(score "$OUT/thumb_$f")"
  if awk -v a="$sc" -v b="$peak" 'BEGIN { exit !(a > b) }'; then best=$k; peak=$sc; mark=" <- best"; else mark=; fi
  printf '%3d  sharpness %8s  max %3s  saturated %7s%s\n' $k "$sc" "$mx" "$ns" "$mark"
done
rm -f "$OUT/score.bmp"
kill -TERM $$
