#!/usr/bin/env bash
# Double-click (choose "Run") or run:  bash INSTALL-Linux.sh
# In the setup folder it installs from ./dist; on its own it fetches the installer
# from the official repository. Either way the release signature is checked first.
cd "$(dirname "$0")" || exit 1
REPO="${IVC_REPO:-IshervonsAI/IVC}"
if [ -f dist/SHA256SUMS ] && [ -f install.sh ]; then
  IVC_DOWNLOAD_BASE="file://$PWD/dist" IVC_REPO="$REPO" bash ./install.sh "$@"
elif s="$(curl -fsSL --retry 3 "https://raw.githubusercontent.com/$REPO/main/install.sh")"; then
  IVC_REPO="$REPO" bash -c "$s" -- "$@"
else
  echo "The installer could not be downloaded. Check the internet connection (and that curl is installed: sudo apt install curl), then try again."
fi
echo; read -r -p "Press Enter to close this window." _
