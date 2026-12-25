#!/bin/bash
# tour.sh APP OUT: the speed tour (ios/App/Preview/PreviewTour.swift) on the booted simulator DEVICE:
# opens the main pages with 2,000 documents and keeps how long the main thread was held (tour-….txt).
# Then the same again with the sampler on, for where its time went (tour-….sample.txt): it stops the
# app for each sample, so the times of that second launch (tour-…-traced.txt) say nothing.
# EXTRA holds more launch options. TRACE=0 leaves that second part out.
set -u
APP=$1
OUT=$2
ID=com.almailgroup.mahamone
mkdir -p "$OUT"
xcrun simctl install "$DEVICE" "$APP" || exit 1

# launch FILE [options]: opens the app in preview mode, what it writes going to FILE; its pid is in $pid.
launch() {
  local file=$1
  shift
  : > "$file"
  local launched
  launched=$(xcrun simctl launch --stdout="$file" --stderr=/dev/null "$DEVICE" "$ID" \
    -MahamPreview 1 -MahamScheme light -MahamLanguage en ${EXTRA:-} "$@") || exit 1
  pid=${launched##* }
}

# written FILE LINE SECONDS: waits until the tour has written LINE, that long at most.
written() {
  local waited=0
  until grep -q "^TOUR	$2" "$1"; do
    [ "$waited" -ge "$3" ] && return 1
    sleep 1
    waited=$((waited + 1))
  done
}

close() { xcrun simctl terminate "$DEVICE" "$ID" > /dev/null 2>&1; }

# The figures first, with nothing else at work.
for records in ${RECORDS:-2000}; do
  file="$PWD/$OUT/tour-$records.txt"
  launch "$file" -MahamTour 1 -MahamRecords "$records"
  written "$file" end 300
  close
  echo "== $records documents"
  grep "^TOUR" "$file" | cut -f2-
done

[ "${TRACE:-1}" = 0 ] && exit 0

# The sampler's first run reads the system's symbols, minutes on a fresh Mac: the tour would be over
# before it began. So it does that with the app standing still.
launch "$PWD/$OUT/warm.txt"
sleep 8
sample "$pid" 1 10 -mayDie -file "$OUT/warm.sample.txt" > /dev/null 2>&1
close
rm -f "$OUT/warm.txt" "$OUT/warm.sample.txt"

# One trace of the whole tour, which waits after its first line for the sampler to be on.
for records in ${RECORDS:-2000}; do
  file="$PWD/$OUT/tour-$records-traced.txt"
  launch "$file" -MahamTour 1 -MahamTourWait 12 -MahamRecords "$records"
  if written "$file" launch 60; then
    sample "$pid" 150 5 -mayDie -file "$OUT/tour-$records.sample.txt" > /dev/null 2>&1 &
    written "$file" end 300
    wait
  fi
  close
done
