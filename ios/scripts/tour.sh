#!/bin/bash
# tour.sh APP OUT: the speed tour (ios/App/Preview/PreviewTour.swift) on the booted simulator DEVICE:
# opens the main pages with 2,000 documents and keeps how long the main thread was held (tour.txt),
# and where its time went (tour-…-1 and -2.sample.txt).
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
  # Once the first screen is up: started with the app, it once caught nothing but the app waiting.
  # In two halves, as a page is easier to find in a shorter one.
  (
    for _ in $(seq 1 60); do grep -q "^TOUR	launch" "$file" && break; sleep 0.5; done
    for half in 1 2; do
      sample "$pid" 70 3 -mayDie -file "$OUT/tour-$records-$half.sample.txt" > /dev/null 2>&1
    done
  ) &
  for _ in $(seq 1 60); do
    grep -q "^TOUR	end" "$file" && break
    sleep 5
  done
  echo "== $records documents"
  grep "^TOUR" "$file" | cut -f2-
  wait
  xcrun simctl terminate "$DEVICE" "$ID" > /dev/null 2>&1
done
