#!/bin/zsh
# Testet die Meeting-Mitschrift ohne echten Anruf: zwei synthetische Stimmen (say),
# Abschnittsbildung, Transkription über den laufenden Eppur-Dienst, Sprecher und Echo-Filter.
# Aufruf: Eppur/scripts/test-meeting.sh [Port]   (Standard 47823)
# Ergebnis: letzte Zeile PASS oder FAIL, Exit-Code 0 oder 1.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PORT="${1:-47823}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

lines=(
  "ich|Hallo zusammen, heute geht es um den Zeitplan für die neue Website."
  "gegenueber|Danke. Die Startseite gefällt uns, aber die Navigation ist zu voll."
  "ich|Dann kürzen wir auf fünf Punkte. Ich schicke bis Freitag einen neuen Entwurf."
  "gegenueber|Einverstanden. Das Budget für die Fotos kläre ich mit der Geschäftsführung."
  "ich|Gut, dann bleibt der Start am fünfzehnten März."
)
mkdir -p "$WORK/lines"
i=0
for entry in $lines; do
  i=$((i + 1))
  who="${entry%%|*}"; text="${entry#*|}"
  voice=${VOICE_OTHERS:-Anna}; [[ $who == ich ]] && voice=Anna
  say -v "$voice" -o "$WORK/lines/$who-$i.aiff" "$text"
done

swiftc -O -o "$WORK/meeting-test" \
  "$ROOT/Eppur/MeetingTranscript.swift" "$ROOT/Eppur/MeetingAudio.swift" \
  "$ROOT/scripts/meeting-test/Stubs.swift" "$ROOT/scripts/meeting-test/main.swift"

echo "▸ Kopfhörer (getrennte Spuren)"
"$WORK/meeting-test" "$WORK/lines" "$PORT"
echo "▸ Lautsprecher (Mikrofon hört das Gegenüber mit)"
"$WORK/meeting-test" "$WORK/lines" "$PORT" --echo
