#!/usr/bin/env sh
# Generates the Dart API client from the server's OpenAPI contract (ADR-0005).
# Usage: tool/generate_api.sh [path/to/lartheca.v1.yaml]
# Requires Docker. Output goes to lib/generated/ (git-ignored).
set -eu

spec="${1:-../server/contracts/openapi/lartheca.v1.yaml}"
if [ ! -f "$spec" ]; then
  echo "OpenAPI contract not found: $spec" >&2
  echo "Clone lartheca/server next to this repository or pass the path." >&2
  exit 1
fi

spec_dir="$(cd "$(dirname "$spec")" && pwd)"
docker run --rm \
  -v "$spec_dir:/spec:ro" \
  -v "$(pwd)/lib/generated:/out" \
  openapitools/openapi-generator-cli:v7.10.0 generate \
  -i "/spec/$(basename "$spec")" \
  -g dart-dio \
  -o /out/lartheca_api \
  --additional-properties=pubName=lartheca_api,nullableFields=true
