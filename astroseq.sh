#!/bin/bash
# astroseq.sh - take a sequence of RAW exposures on a USB-tethered Canon EOS with gphoto2.
#
# Usage: astroseq.sh NFRAMES EXPTIME [OUTDIR]
#   Dial on M: EXPTIME is a camera shutter speed (e.g. 30, 15, 1/2); the camera times it.
#   Dial on B: EXPTIME is whole seconds (e.g. 120); the Mac times it.
#   OUTDIR defaults to ~/Pictures/astro/<local date>.
# Aperture, ISO, white balance, focus etc. are left as set on the camera.
# Writes OUTDIR/<UTC start>_<seq>.cr3 and appends per-frame EXIF to OUTDIR/log.csv.
# Ctrl-C stops after closing the shutter.
set -u
N=${1:?usage: astroseq.sh NFRAMES EXPTIME [OUTDIR]}
T=${2:?usage: astroseq.sh NFRAMES EXPTIME [OUTDIR]}
OUT=${3:-$HOME/Pictures/astro/$(date +%Y-%m-%d)}
mkdir -p "$OUT"
LOG="$OUT/log.csv"

# macOS camera daemons grab the USB device whenever gphoto2 lets go of it
free() { killall -9 ptpcamerad mscamerad-xpc 2>/dev/null; }
cfg() { free; gphoto2 --get-config "$1" 2>/dev/null | sed -n 's/^Current: //p'; }
# "Release Full" does not end a bulb exposure on the R6 Mark III; "Release" does
release() { free; gphoto2 --set-config eosremoterelease=Release >/dev/null 2>&1; }

caffeinate -dims -w $$ &

if [ "$(cfg autoexposuremodedial)" = "Bulb" ]; then
  mode=bulb
  case "$T" in *[!0-9]*) echo "bulb exposure must be whole seconds"; exit 1;; esac
  trap 'echo; echo "interrupted, closing shutter"; release; exit 130' INT TERM
else
  mode=timed
  free
  gphoto2 --set-config shutterspeed="$T" 2>/dev/null ||
    { echo "shutter speed '$T' not available; for longer than 30 s set the dial to B"; exit 1; }
fi
echo "mode=$mode exp=$T frames=$N aperture=$(cfg aperture) iso=$(cfg iso)" \
     "battery=$(cfg batterylevel) out=$OUT"
[ -f "$LOG" ] || echo "file,date_utc,subsec,exptime,fnumber,iso,temp_c,shutter_mode" > "$LOG"

shoot() {
  free
  if [ $mode = timed ]; then
    gphoto2 --capture-image-and-download --filename "$1.%C"
  else
    gphoto2 --set-config eosremoterelease="Press Full MF" --wait-event=${T}s \
            --set-config eosremoterelease=Release --wait-event-and-download=20s \
            --filename "$1.%C"
  fi
}

for i in $(seq 1 "$N"); do
  for attempt in 1 2; do
    stem="$OUT/$(date -u +%Y%m%dT%H%M%S)_$(printf %04d "$i")"
    msg=$(shoot "$stem" 2>&1)
    f=$(ls "$stem".* 2>/dev/null | head -1)
    [ -n "$f" ] && break
    echo "frame $i attempt $attempt failed: $(echo "$msg" | grep -i -m1 error)"
    [ $mode = bulb ] && release
    sleep 2
  done
  [ -n "$f" ] || continue
  meta=$(exiftool -s3 -d '%Y-%m-%dT%H:%M:%S' -DateTimeOriginal -SubSecTimeOriginal \
         -ExposureTime -FNumber -ISO -CameraTemperature -ShutterMode "$f" | paste -sd, -)
  echo "$(basename "$f"),$meta" >> "$LOG"
  echo "[$i/$N] $(basename "$f")  $meta"
done
echo "done: battery=$(cfg batterylevel)"
