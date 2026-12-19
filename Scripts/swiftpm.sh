#!/bin/zsh
# SwiftPM for MacDynPaperKit from the command line, built in Xcode's DerivedData instead of
# MacDynPaperKit/.build (Xcode itself already builds the package there).
#
#   Scripts/swiftpm.sh test
#   Scripts/swiftpm.sh run mdp diagnose
#   Scripts/swiftpm.sh build
#
# Works from any folder. SwiftPM has no setting for this, so every call passes --scratch-path.
set -euo pipefail

(( $# )) || { print -u2 "usage: ${0:t} build|test|run [arguments]"; exit 64; }
subcommand=$1
shift
exec swift "$subcommand" \
  --package-path "${0:A:h:h}/MacDynPaperKit" \
  --scratch-path "$HOME/Library/Developer/Xcode/DerivedData/MacDynPaperKit-SwiftPM" \
  "$@"
