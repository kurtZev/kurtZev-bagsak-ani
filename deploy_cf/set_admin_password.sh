#!/bin/sh
# Sets a TEMPORARY BagsakAni super admin password (account sptech.corp@gmail.com).
# You type it; it is hidden and stored only as a Cloudflare secret. On the next
# container start the server applies each new secret value once (even if the
# account already has a password) and requires choosing a new password at next
# sign-in. Once you have signed in and chosen your own password, delete the secret:
#   HOME="$HOME/.cf-sptech" npx wrangler secret delete BAGSAKANI_SUPERADMIN_PASSWORD --name bagsakani-api
set -e
cd "$(dirname "$0")"
echo "Choose a temporary super admin password (at least 12 characters):"
HOME="$HOME/.cf-sptech" npx wrangler secret put BAGSAKANI_SUPERADMIN_PASSWORD --name bagsakani-api
echo "Done. The temporary password will be applied on the next server start."
echo "After you sign in and choose your own password, delete the secret with:"
echo "  HOME=\"\$HOME/.cf-sptech\" npx wrangler secret delete BAGSAKANI_SUPERADMIN_PASSWORD --name bagsakani-api"
