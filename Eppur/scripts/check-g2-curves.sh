#!/bin/zsh
# Eppur nutzt nur kontinuierliche Ecken (G2). Kreisbogen-Ecken (G1) sind gesperrt.
# Richtig: RoundedRectangle(cornerRadius: r, style: .continuous), Capsule(style: .continuous),
#          UnevenRoundedRectangle(…, style: .continuous), NSBezierPath.continuous(rect, radius:)
setopt null_glob
cd "$(dirname "$0")/../Eppur"
bad=$(grep -nE 'RoundedRectangle\(|Capsule\(|NSBezierPath\(roundedRect|\.rect\(cornerRadius|cornerRadius = ' *.swift \
  | grep -v 'style: .continuous' | grep -v 'cornerCurve' | grep -v 'UnevenRoundedRectangle')
# Mehrzeilige UnevenRoundedRectangle-Aufrufe: style muss im Aufruf stehen.
uneven=$(perl -0ne 'while (/UnevenRoundedRectangle\(([^()]|\([^()]*\))*\)/g) { print "$ARGV: $&\n" unless $& =~ /style: \.continuous/ }' *.swift)
if [[ -n "$bad$uneven" ]]; then
  print -u2 "G1-Ecken gefunden. Nutze style: .continuous (SwiftUI) oder NSBezierPath.continuous (AppKit):"
  print -u2 "$bad"; [[ -n "$uneven" ]] && print -u2 "$uneven"
  exit 1
fi
echo "G2-Ecken: ok"
