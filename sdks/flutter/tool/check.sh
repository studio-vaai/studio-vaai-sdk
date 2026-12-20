#!/usr/bin/env bash
# The package's static checks, as CI runs them: the analyzer with
# analysis_options.yaml, and the formatter at its page width over every Dart
# file but the generated bindings (`just dart` formats those). Run after
# `flutter pub get`.
set -euo pipefail
cd "$(dirname "$0")/.."
flutter analyze
find hook lib test tool -name '*.dart' -not -path 'lib/src/generated/*' -print0 |
  xargs -0 dart format --output=none --set-exit-if-changed
