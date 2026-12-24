#!/usr/bin/env bash
# Rebuilds Glint for local development, signs it with a stable identity when one
# is available, and opens the app. A stable certificate keeps macOS TCC from
# treating each rebuild as a new app, so Screen Recording and Accessibility
# grants survive.
#
# Usage: ./scripts/dev.sh [--no-open]
#   --no-open         build only; skip launching Glint.app
#   GLINT_SIGN_ID     signing identity override (SHA-1 or name); empty is ignored
set -euo pipefail
cd "$(dirname "$0")/.."

OPEN=1
for arg in "$@"; do
  case "$arg" in
    --no-open) OPEN=0 ;;
    *)
      echo "Unknown argument: $arg" >&2
      echo "Usage: $0 [--no-open]" >&2
      exit 1
      ;;
  esac
done

# First non-revoked SHA-1 whose identity name contains $1.
first_hash_for() {
  local needle="$1" line
  while IFS= read -r line; do
    [[ "$line" == *CSSMERR_TP_CERT_REVOKED* ]] && continue
    [[ "$line" == *"$needle"* ]] || continue
    if [[ "$line" =~ ([0-9A-Fa-f]{40}) ]]; then
      printf '%s\n' "${BASH_REMATCH[1]}"
      return 0
    fi
  done <<< "$IDENTITIES"
  return 1
}

identity_label() {
  local hash="$1" line
  while IFS= read -r line; do
    [[ "$line" == *"$hash"* ]] || continue
    if [[ "$line" =~ \"([^\"]+)\" ]]; then
      printf '%s\n' "${BASH_REMATCH[1]}"
      return 0
    fi
  done <<< "$IDENTITIES"
  printf '%s\n' "$hash"
}

xcodegen

IDENTITIES="$(security find-identity -v -p codesigning)"
SIGN_ID=""
SIGN_LABEL=""

if [ -n "${GLINT_SIGN_ID:-}" ]; then
  SIGN_ID="$GLINT_SIGN_ID"
  SIGN_LABEL="$(identity_label "$SIGN_ID")"
  echo "Using signing identity from GLINT_SIGN_ID: $SIGN_LABEL ($SIGN_ID)"
else
  SIGN_ID="$(first_hash_for "Developer ID Application:" || true)"
  if [ -z "$SIGN_ID" ]; then
    SIGN_ID="$(first_hash_for "Apple Development:" || true)"
  fi
  if [ -z "$SIGN_ID" ]; then
    SIGN_ID="-"
    echo "No valid Developer ID Application or Apple Development certificate found; signing ad hoc (-)."
  else
    SIGN_LABEL="$(identity_label "$SIGN_ID")"
    echo "Using signing identity: $SIGN_LABEL ($SIGN_ID)"
  fi
fi

DD=build/dev
APP="$DD/Build/Products/Debug/Glint.app"

if [ "$SIGN_ID" = "-" ]; then
  # Signing.xcconfig already sets CODE_SIGN_STYLE=Manual and an empty
  # DEVELOPMENT_TEAM. Passing CODE_SIGN_STYLE=Manual on the command line with
  # ad-hoc "-" can make Xcode demand a development team, so omit it here.
  xcodebuild -project Glint.xcodeproj -scheme Glint -configuration Debug \
    -derivedDataPath "$DD" CODE_SIGN_IDENTITY="-" build
else
  xcodebuild -project Glint.xcodeproj -scheme Glint -configuration Debug \
    -derivedDataPath "$DD" CODE_SIGN_IDENTITY="$SIGN_ID" CODE_SIGN_STYLE=Manual build
fi

# Quit the running copy only once there is a new one to open, so a failed build leaves Glint running.
if [ "$OPEN" -eq 1 ]; then
  pkill -x -U "$(id -u)" Glint || true
  for _ in {1..50}; do pgrep -x -U "$(id -u)" Glint >/dev/null || break; sleep 0.1; done
  open "$APP"
fi
