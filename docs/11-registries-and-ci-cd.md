# 11. Registries and CI/CD

## Contents

1. [Tagging strategy](#1-tagging-strategy)
2. [Log in to common registries](#2-log-in-to-common-registries)
3. [Run your own registry](#3-run-your-own-registry)
4. [Move images without a registry](#4-move-images-without-a-registry)
5. [GitHub Actions: build, scan, push](#5-github-actions-build-scan-push)
6. [Test inside the pipeline](#6-test-inside-the-pipeline)
7. [Deploy to a server](#7-deploy-to-a-server)

## 1. Tagging Strategy

`latest` is only a default tag name. It does **not** mean "newest" and it changes underneath you.

| Tag | Example | Use |
|-----|---------|-----|
| Full version | `myapp:1.4.2` | Releases. Never overwrite it |
| Minor / major | `myapp:1.4`, `myapp:1` | Let users follow a release line |
| Git commit | `myapp:sha-3f9c2a1` | Trace any image back to its exact code |
| Branch | `myapp:main` | Latest build of a branch, for staging |
| Digest | `myapp@sha256:...` | Exact, immutable reference for production deploys |

```bash
docker build -t myapp:1.4.2 -t myapp:1.4 -t myapp:1 -t myapp:sha-$(git rev-parse --short HEAD) .
```

## 2. Log In to Common Registries

Always pass tokens on stdin, never as a `-p` argument (it lands in shell history).

```bash
# Docker Hub (use an access token, not your password)
echo "$DOCKERHUB_TOKEN" | docker login -u youruser --password-stdin

# GitHub Container Registry
echo "$GITHUB_TOKEN" | docker login ghcr.io -u youruser --password-stdin
docker tag myapp ghcr.io/youruser/myapp:1.0

# AWS ECR
aws ecr get-login-password --region eu-west-1 \
  | docker login --username AWS --password-stdin 123456789012.dkr.ecr.eu-west-1.amazonaws.com

# Google Artifact Registry
gcloud auth configure-docker europe-west1-docker.pkg.dev

# Azure Container Registry
az acr login --name myregistry

# Log out (removes stored credentials)
docker logout ghcr.io
```

Credentials are stored in `~/.docker/config.json`. Install a
[credential helper](https://github.com/docker/docker-credential-helpers) so they are kept in the OS keychain instead of base64 text.

Docker Hub limits anonymous pulls. Log in on CI runners and servers, or use a mirror.

## 3. Run Your Own Registry

```bash
docker run -d --name registry -p 5000:5000 --restart unless-stopped \
  -v registry-data:/var/lib/registry registry:2

docker tag myapp:1.0 localhost:5000/myapp:1.0
docker push localhost:5000/myapp:1.0

# List repositories
curl http://localhost:5000/v2/_catalog
```

For anything beyond local testing, put it behind TLS and authentication, or use
[Harbor](https://goharbor.io/) or a cloud registry.

## 4. Move Images Without a Registry

```bash
# Save an image (with all layers and tags) to a file
docker save myapp:1.0 | gzip > myapp-1.0.tar.gz

# Load it on another machine
gunzip -c myapp-1.0.tar.gz | docker load

# Copy straight to a remote host over SSH
docker save myapp:1.0 | ssh user@server docker load
```

| | `save` / `load` | `export` / `import` |
|-|-----------------|---------------------|
| Works on | Images | Containers |
| Keeps | Layers, tags, history, CMD/ENV | Only the flattened filesystem |
| Use for | Moving images between hosts | Rarely; making a single-layer base |

## 5. GitHub Actions: Build, Scan, Push

`.github/workflows/docker-publish.yml`:

```yaml
name: Build and publish image

on:
  push:
    branches: [main]
    tags: ["v*.*.*"]
  pull_request:

permissions:
  contents: read
  packages: write

env:
  IMAGE: ghcr.io/${{ github.repository }}

jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4

      - uses: docker/setup-qemu-action@v3
      - uses: docker/setup-buildx-action@v3

      - name: Log in to GHCR
        if: github.event_name != 'pull_request'
        uses: docker/login-action@v3
        with:
          registry: ghcr.io
          username: ${{ github.actor }}
          password: ${{ secrets.GITHUB_TOKEN }}

      # Generates tags: branch name, PR number, semver from git tags, short SHA
      - name: Image metadata
        id: meta
        uses: docker/metadata-action@v5
        with:
          images: ${{ env.IMAGE }}
          tags: |
            type=ref,event=branch
            type=ref,event=pr
            type=semver,pattern={{version}}
            type=semver,pattern={{major}}.{{minor}}
            type=sha

      # Build once for scanning (loaded locally, single platform)
      - name: Build for scan
        uses: docker/build-push-action@v6
        with:
          context: .
          load: true
          tags: scan-me:ci
          cache-from: type=gha
          cache-to: type=gha,mode=max

      - name: Scan for vulnerabilities
        uses: aquasecurity/trivy-action@0.28.0   # check for the latest release
        with:
          image-ref: scan-me:ci
          severity: HIGH,CRITICAL
          exit-code: "1"
          ignore-unfixed: true

      # Multi-platform build and push (reuses the cache from above)
      - name: Build and push
        uses: docker/build-push-action@v6
        with:
          context: .
          platforms: linux/amd64,linux/arm64
          push: ${{ github.event_name != 'pull_request' }}
          tags: ${{ steps.meta.outputs.tags }}
          labels: ${{ steps.meta.outputs.labels }}
          cache-from: type=gha
          cache-to: type=gha,mode=max
          provenance: mode=max
          sbom: true
```

Tips:

- Pin third-party actions to a release tag or, stricter, a commit SHA.
- Pull requests from forks don't get secrets: build them, but don't push.
- Use `docker/build-push-action`'s `build-args` and `secrets` inputs for build arguments and build secrets.

## 6. Test Inside the Pipeline

Add a test stage to the Dockerfile so tests run in the same environment as production:

```dockerfile
FROM node:24-alpine AS deps
WORKDIR /app
COPY package*.json ./
RUN npm ci

FROM deps AS test
COPY . .
RUN npm test

FROM deps AS build
COPY . .
RUN npm run build
```

```bash
docker build --target test .     # fails the pipeline if tests fail
```

Integration tests against real services:

```bash
docker compose -f compose.yaml -f compose.test.yaml up -d --wait
docker compose run --rm app npm run test:integration
docker compose down -v
```

## 7. Deploy to a Server

Simplest working setup for a single server:

```bash
# Point the local CLI at the remote daemon over SSH (no open Docker port needed)
docker context create prod --docker "host=ssh://deploy@my-server"
docker context use prod

docker compose -f compose.yaml -f compose.prod.yaml pull
docker compose -f compose.yaml -f compose.prod.yaml up -d --remove-orphans

docker context use default
```

Or as a one-off: `DOCKER_HOST=ssh://deploy@my-server docker ps`.

Zero-downtime and multiple servers need an orchestrator (Kubernetes, Docker Swarm, Nomad)
or a platform (ECS, Cloud Run, Fly.io, Azure Container Apps).

---

Previous: [Debugging and Inspection](10-debugging-and-inspection.md) | Next: [How Docker Works and Gotchas](12-internals-and-gotchas.md)
