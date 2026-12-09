#!/bin/sh
# Asks for the three backend secrets one by one and stores them in the
# Cloudflare Worker "bagsakani-api". What you paste is hidden and never saved
# on this Mac. Run:  sh ~/bagsakani/deploy_cf/set_secrets.sh
set -e
cd "$(dirname "$0")"
for name in DB_PASSWORD R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY; do
  echo ""
  case $name in
    DB_PASSWORD) echo "1/3  Supabase database password (BagsakAni project -> Database settings -> Reset database password)";;
    R2_ACCESS_KEY_ID) echo "2/3  R2 token: Access Key ID";;
    R2_SECRET_ACCESS_KEY) echo "3/3  R2 token: Secret Access Key";;
  esac
  HOME="$HOME/.cf-sptech" npx wrangler secret put "$name"
done
echo ""
echo "Done. Tell Claude the secrets are in."
