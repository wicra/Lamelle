#!/usr/bin/env bash
# Tries the app on a simulated iPhone, with pictures of the screen and the log in build/iphone. The engine is in
# ios/engine/iphonesimulator, see README.md.
set -uo pipefail
out=build/iphone
mkdir -p "$out"

phone=$(xcrun simctl list devices available | sed -n 's/^ *\(iPhone [0-9][^(]*\) (\([0-9A-F-]*\)).*/\2 \1/p' | tail -1)
echo "On $phone"
phone=${phone%% *}
xcrun simctl boot "$phone" && xcrun simctl bootstatus "$phone" -b > /dev/null
xcrun simctl spawn "$phone" log stream --style compact --predicate 'process == "Runner"' > "$out/log.txt" 2>&1 &
log=$!
(while sleep 1.5; do xcrun simctl io "$phone" screenshot "$out/$(date +%s).png" > /dev/null 2>&1; done) &
eye=$!

# Half an hour at most (a Mac has no "timeout"), so that a phone that stops answering still tells what it was doing.
perl -e 'alarm shift; exec @ARGV' 1800 flutter test integration_test/app_test.dart -d "$phone" 2>&1 |
  tee "$out/test.txt" | awk '{ print substr($0, 1, 300); fflush() }'
code=$?

kill $log $eye
if [ $code -ne 0 ]; then
  echo "---- The last lines of the phone:"
  grep -v 'CFNetwork\|RunningBoard\|BackBoard' "$out/log.txt" | tail -60 | cut -c1-260
  for report in ~/Library/Logs/DiagnosticReports/Runner*; do
    [ -f "$report" ] || continue
    echo "---- $report"
    python3 integration_test/crash.py "$report"
  done
fi
echo "::group::Pictures"
python3 integration_test/sheet.py "$out" | base64 | fold -w 200
echo "::endgroup::"
exit $code
