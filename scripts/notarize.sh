#!/bin/zsh
# Submits and staples a Developer ID build. Requires:
#   NAR_SIGNING_MODE=developer-id and a notarytool keychain profile.
set -euo pipefail
cd "${0:A:h:h}"
app=${1:?"Usage: scripts/notarize.sh PATH/Nar.app"}
profile=${NAR_NOTARY_PROFILE:?"Set NAR_NOTARY_PROFILE to the notarytool keychain profile."}
archive=$(mktemp -d)/Nar.zip
trap 'rm -rf "${archive:h}"' EXIT
ditto -c -k --keepParent "$app" "$archive"
xcrun notarytool submit "$archive" --keychain-profile "$profile" --wait
xcrun stapler staple "$app"
spctl -a -vv "$app"
