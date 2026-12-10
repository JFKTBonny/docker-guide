#!/usr/bin/env bash
# Verify an image's cosign signature, then pull exactly the digest that was verified.
# Pulling by digest means the tag cannot be moved between the check and the pull.
#
# Usage:
#   ./verify-and-pull.sh IMAGE[:TAG] COSIGN_VERIFY_ARGS...
#
# Examples:
#   # Key pair
#   ./verify-and-pull.sh ghcr.io/youruser/myapp:1.0 --key cosign.pub
#
#   # Keyless, signed by a GitHub Actions workflow
#   ./verify-and-pull.sh ghcr.io/youruser/myapp:1.0 \
#     --certificate-identity-regexp '^https://github.com/youruser/myapp/.github/workflows/' \
#     --certificate-oidc-issuer https://token.actions.githubusercontent.com
#
# Uses a local cosign binary if installed, otherwise the official cosign container.
# Prints the verified IMAGE@DIGEST on the last line. Use that in compose.yaml or docker run.
set -euo pipefail

if [ "$#" -lt 2 ]; then
  sed -n '2,20p' "$0"
  exit 2
fi

image=$1; shift

# Strip any tag or digest to get the repository name
repo=${image%@*}
if [[ "${repo##*/}" == *:* ]]; then
  repo=${repo%:*}
fi

echo "Resolving digest of $image ..."
digest=$(docker buildx imagetools inspect "$image" --format '{{.Manifest.Digest}}')
ref="$repo@$digest"
echo "  $ref"

if command -v cosign >/dev/null 2>&1; then
  cosign_cmd=(cosign)
else
  # Mount the current folder so key files given as relative paths are found
  cosign_cmd=(docker run --rm --network host -u "$(id -u):$(id -g)" -e HOME=/tmp
              -v "$HOME/.docker:/tmp/.docker:ro" -v "$PWD:/work:ro" -w /work
              ghcr.io/sigstore/cosign/cosign:latest)
fi

echo "Verifying signature ..."
if ! "${cosign_cmd[@]}" verify "$@" "$ref" >/dev/null; then
  echo "✘ No valid signature for $ref. Not pulling." >&2
  exit 1
fi
echo "✔ Signature valid"

docker pull "$ref"
echo "$ref"
