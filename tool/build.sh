#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
: "${SUPABASE_ANON_KEY:?Set the public Supabase anon or publishable key}"
flutter pub get
flutter build web --no-pub --release --wasm --no-web-resources-cdn --pwa-strategy=none \
  --dart-define="SUPABASE_ANON_KEY=$SUPABASE_ANON_KEY" \
  --dart-define="SUPABASE_URL=${SUPABASE_URL:-https://jtvxrwybwvgpqobyhaoy.supabase.co}"
dart compile wasm -O2 --no-source-maps lib/worker.dart -o build/web/transfer.wasm
dart compile js -O2 --no-source-maps lib/worker.dart -o build/web/transfer.js
rm -f build/web/transfer.js.deps build/web/.last_build_id
