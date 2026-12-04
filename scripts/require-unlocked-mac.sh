#!/bin/bash
# Stops a run that signs with Xcode's Apple account while this Mac's screen is locked. The Keychain is locked then too:
# xcodebuild can't read the account's login, and Xcode drops the account from its list. After that nothing can be signed
# or uploaded until the owner signs in again (Xcode → Settings → Accounts). Seen on 2026-12-04.
set -euo pipefail
state="$(/usr/sbin/ioreg -n Root -d1 | /usr/bin/awk -F' = ' '/"IOConsoleLocked"/ { print $2 }')"
[ "$state" = No ] && exit 0
if [ "$state" = Yes ]; then
    echo "The Mac's screen is locked: signing now would make Xcode lose its Apple account. Unlock it and run this again." >&2
else
    echo "Could not read whether the Mac's screen is locked (ioreg, IOConsoleLocked): not signing." >&2
fi
exit 1
