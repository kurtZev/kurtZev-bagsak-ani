#!/bin/sh
# Sets the BagsakAni super admin password (account sptech.corp@gmail.com) ONCE.
# You type it; it is hidden and stored only as a Cloudflare secret. On the next
# start the server applies it to the admin account (only if that account has
# no password yet), then you can delete the secret:
#   HOME="$HOME/.cf-sptech" npx wrangler secret delete BAGSAKANI_SUPERADMIN_PASSWORD
set -e
cd "$(dirname "$0")"
echo "Choose the super admin password (at least 12 characters):"
HOME="$HOME/.cf-sptech" npx wrangler secret put BAGSAKANI_SUPERADMIN_PASSWORD
echo "Done. Tell Claude the admin password is set."
