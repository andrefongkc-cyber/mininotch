#!/bin/bash
# Make a version already in appcast.xml a forced update, or an ordinary one again.
#
#   Scripts/force-update.sh 0.8.3          # forced: copies cannot skip or postpone it
#   Scripts/force-update.sh 0.8.3 --undo   # back to an ordinary update
#
# A forced update is Sparkle's critical update. Copies set to Install Automatically install it as
# soon as it has downloaded, without waiting for the notch to close or a timer to finish. Copies set
# to Ask First get a window that says "An important update … is ready to install" with only an
# Install button: no Skip, no Remind Me Later, and a version skipped before is offered anyway. Every
# copy checks on its own schedule (three hours by default, up to a week if someone chose that), so
# it reaches people over the next few hours, not at once. A copy with automatic checks off, or
# older than 0.7.0 (no Sparkle), never hears of it.
#
# This only edits the file. Commit and push appcast.xml for it to take effect: the feed copies read
# (mininotch.vercel.app/appcast.xml) passes on the pushed file, uncached.
set -euo pipefail
cd "$(dirname "$0")/.." || exit 1

VERSION=${1:?usage: Scripts/force-update.sh <version> [--undo]}
UNDO=0
[ "${2:-}" = "--undo" ] && UNDO=1

python3 - appcast.xml "$VERSION" "$UNDO" <<'PY'
import re, sys
feed, version, undo = sys.argv[1], sys.argv[2], sys.argv[3] == "1"
text = open(feed).read()
pattern = re.compile(r"    <item>\n(?:(?!</item>).)*?<sparkle:version>" + re.escape(version) + r"</sparkle:version>.*?</item>\n", re.S)
match = pattern.search(text)
if not match:
    sys.exit(f"{feed} has no entry for {version}")
item = match.group(0)
item = item.replace("      <sparkle:criticalUpdate/>\n", "")
if not undo:
    marker = "      <description>"
    assert marker in item, "the entry has no <description> line"
    item = item.replace(marker, "      <sparkle:criticalUpdate/>\n" + marker, 1)
open(feed, "w").write(text[:match.start()] + item + text[match.end():])
print(f"{feed}: MiniNotch {version} is now " + ("an ordinary update" if undo else "a forced update"))
PY
echo "Commit and push appcast.xml for this to take effect."
