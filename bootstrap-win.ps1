
#!/usr/bin/env bash
set -euo pipefail

REPO="omniq-dev/ca-installer"
ASSET_NAME="ca-installer-linux.tar.gz"
STAGE="/var/tmp/ca-install"
ARCHIVE="/var/tmp/$ASSET_NAME"

if [[ $EUID -ne 0 ]]; then
  echo "ERROR: Run with sudo." >&2
  exit 1
fi

SCRIPT=$(find "$STAGE" -maxdepth 3 -type f -name "install.sh" 2>/dev/null | head -n 1 || true)

if [[ -z "$SCRIPT" ]]; then
  read -rsp "Enter deployment token: " TOKEN </dev/tty
  TOKEN=$(printf '%s' "$TOKEN" | tr -d '[:space:]')
  echo ""

  echo "==> Looking up latest release..."
  ASSET_URL=$(curl -fsSL \
    -H "Authorization: Bearer $TOKEN" \
    -H "User-Agent: CA-Installer" \
    "https://api.github.com/repos/$REPO/releases/latest" | \
    python3 -c "import sys, json; assets = json.load(sys.stdin)['assets']; print(next((a['url'] for a in assets if a['name'] == '$ASSET_NAME'), ''))")

  if [[ -z "$ASSET_URL" ]]; then
    echo "ERROR: $ASSET_NAME not found (or invalid token)." >&2
    exit 1
  fi

  echo "==> Downloading $ASSET_NAME..."
  mkdir -p "$STAGE"
  curl -fL \
    -H "Authorization: Bearer $TOKEN" \
    -H "Accept: application/octet-stream" \
    -o "$ARCHIVE" "$ASSET_URL"

  echo "==> Extracting to $STAGE..."
  tar -xzf "$ARCHIVE" -C "$STAGE"
  rm -f "$ARCHIVE"

  SCRIPT=$(find "$STAGE" -maxdepth 3 -type f -name "install.sh" 2>/dev/null | head -n 1 || true)
  if [[ -z "$SCRIPT" ]]; then
    echo "ERROR: install.sh not found inside $STAGE after extraction." >&2
    exit 1
  fi
  chmod +x "$SCRIPT"
else
  echo "==> Found staged files from previous run, skipping download."
fi

if "$SCRIPT" "$@"; then
  echo "==> Cleaning up staging files..."
  rm -rf "$STAGE"
fi
