#!/bin/sh
# Run the Mariner backend with the demo console.
set -e
cd "$(dirname "$0")/../backend"
cargo run --release -- --host "${MARINER_HOST:-127.0.0.1}" --port "${MARINER_PORT:-8787}" "$@"
