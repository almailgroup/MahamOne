#!/bin/bash
# tour.sh APP OUT: the speed tour (ios/App/Preview/PreviewTour.swift) on the booted simulator DEVICE:
# opens the main pages with 2,000 documents and keeps how long the main thread was held (tour.txt),
# and where its time went (tour.sample.txt).
set -u
APP=$1
OUT=$2
ID=com.almailgroup.mahamone
mkdir -p "$OUT"
xcrun simctl install "$DEVICE" "$APP" || exit 1
for records in ${RECORDS:-2000}; do
  file="$PWD/$OUT/tour-$records.txt"
  : > "$file"
  launched=$(xcrun simctl launch --stdout="$file" --stderr=/dev/null "$DEVICE" "$ID" \
    -MahamPreview 1 -MahamTour 1 -MahamRecords "$records" -MahamScheme light -MahamLanguage en) || exit 1
  pid=${launched##* }
  sample "$pid" 60 5 -mayDie -file "$OUT/tour-$records.sample.txt" > /dev/null 2>&1 &
  for _ in $(seq 1 60); do
    grep -q "^TOUR	end" "$file" && break
    sleep 5
  done
  echo "== $records documents"
  grep "^TOUR" "$file" | cut -f2-
  wait
  xcrun simctl terminate "$DEVICE" "$ID" > /dev/null 2>&1
done
