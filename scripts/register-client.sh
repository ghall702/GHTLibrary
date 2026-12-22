#!/bin/sh
# HISTORICAL: the app is already registered (client 3c4bc57d-caaa-4eb3-a59f-4c9bbd0883ba)
# and open registration on the server is now closed, so this script will be
# refused. Kept for reference only.
#
# Registers "George Hall Library for Mac" as a public OAuth client, ONCE, at
# development time. Prints the client_id. With --write it also puts the
# client_id into GeorgeHallLibrary/Config/AppConfig.swift.
#
# Give the printed client_id to George so the server can be locked to this app.
# No secret is involved: the app is a public client (PKCE, no client secret).
set -eu

API="https://library.georgehalltuition.com/api/app/v1"
cd "$(dirname "$0")/.."

discovery=$(curl -fsS "$API")
registration=$(printf '%s' "$discovery" | tr -d '\n' | sed -n 's/.*"registration_endpoint" *: *"\([^"]*\)".*/\1/p')
if [ -z "$registration" ]; then
  echo "No registration_endpoint in $API" >&2
  exit 1
fi

response=$(curl -fsS -X POST "$registration" \
  -H 'Content-Type: application/json' \
  -d '{"client_name":"George Hall Library for Mac","redirect_uris":["ghlibrary://oauth/callback"],"grant_types":["authorization_code","refresh_token"],"response_types":["code"],"token_endpoint_auth_method":"none"}')

client_id=$(printf '%s' "$response" | tr -d '\n' | sed -n 's/.*"client_id" *: *"\([^"]*\)".*/\1/p')
if [ -z "$client_id" ]; then
  echo "Registration failed: $response" >&2
  exit 1
fi

echo "client_id: $client_id"
if [ "${1:-}" = "--write" ]; then
  sed -i '' "s/static let clientID = \".*\"/static let clientID = \"$client_id\"/" GeorgeHallLibrary/Config/AppConfig.swift
  echo "Written to GeorgeHallLibrary/Config/AppConfig.swift"
fi
