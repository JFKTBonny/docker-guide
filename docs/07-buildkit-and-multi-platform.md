# 7. BuildKit, Buildx and Multi-Platform Builds

BuildKit is the build engine behind `docker build` (the default since Docker 23).
`docker buildx` is the CLI that exposes its advanced features.

## Contents

1. [Useful build flags](#1-useful-build-flags)
2. [Modern Dockerfile syntax](#2-modern-dockerfile-syntax)
3. [Mount types](#3-mount-types)
4. [Multi-platform images (amd64 + arm64)](#4-multi-platform-images-amd64--arm64)
5. [Cross-compiling instead of emulating](#5-cross-compiling-instead-of-emulating)
6. [Build cache: local, registry, CI](#6-build-cache-local-registry-ci)
7. [Build outputs](#7-build-outputs)
8. [Bake: builds as code](#8-bake-builds-as-code)
9. [Build checks](#9-build-checks)

## 1. Useful Build Flags

```bash
# Show full output of every step (great for debugging RUN commands)
docker build --progress=plain -t myapp .

# Build only up to a named stage (e.g. run tests in a "test" stage)
docker build --target test -t myapp:test .

# Use a Dockerfile with a different name or location
docker build -f docker/Dockerfile.prod -t myapp .

# Build from a Git repository directly (no clone needed)
docker build -t myapp https://github.com/user/repo.git#main

# Pass a build argument
docker build --build-arg APP_VERSION=1.2.3 -t myapp:1.2.3 .

# Tag several names in one build
docker build -t myapp:1.2.3 -t myapp:latest .

# Pull newer versions of base images before building
docker build --pull -t myapp .
```

## 2. Modern Dockerfile Syntax

Put this as the very first line to always get the newest stable Dockerfile features:

```dockerfile
# syntax=docker/dockerfile:1
```

### Heredocs: multi-line scripts without `&& \`

```dockerfile
RUN <<EOF
set -eux
apt-get update
apt-get install -y --no-install-recommends curl
rm -rf /var/lib/apt/lists/*
EOF

# Create a file inline
COPY <<EOF /app/config.ini
[server]
port = 8080
EOF
```

### `COPY --link`

Copies into an independent layer, so changing the base image does not invalidate it.
Rebuilds and rebases are faster.

```dockerfile
COPY --link --from=build /app/server /app/server
```

### `COPY --exclude` and `--parents`

These need a recent Dockerfile frontend. If your builder rejects them,
use `# syntax=docker/dockerfile:1-labs` as the first line.

```dockerfile
# Copy everything except tests
COPY --exclude=*.test.js --exclude=tests/ . .

# Keep directory structure when copying matching files (monorepos)
COPY --parents packages/*/package.json ./
```

## 3. Mount Types

`RUN --mount` gives a command temporary access to files that are **not** saved in the layer.

```dockerfile
# syntax=docker/dockerfile:1

# cache: persist package manager caches between builds
RUN --mount=type=cache,target=/root/.npm npm ci

# apt cache (also stops the base image from deleting it)
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt,sharing=locked \
    apt-get update && apt-get install -y --no-install-recommends gcc

# bind: read files from the context without copying them into a layer
RUN --mount=type=bind,source=requirements.txt,target=/tmp/requirements.txt \
    pip install -r /tmp/requirements.txt

# secret: a file available only during this RUN
RUN --mount=type=secret,id=npmrc,target=/root/.npmrc npm ci

# secret as an environment variable
RUN --mount=type=secret,id=api_token,env=API_TOKEN ./download-assets.sh

# ssh: use your SSH agent to clone private repositories
RUN --mount=type=ssh git clone git@github.com:org/private-lib.git
```

```bash
docker build --secret id=npmrc,src=$HOME/.npmrc .
docker build --secret id=api_token,env=API_TOKEN .
docker build --ssh default .
```

## 4. Multi-Platform Images (amd64 + arm64)

Apple Silicon Macs, AWS Graviton and Raspberry Pi are `arm64`; most servers are `amd64`.
An image built on one will fail on the other with `exec format error`.
A multi-platform image holds both variants under one tag.

```bash
# One-time: create a builder that supports multi-platform builds
docker buildx create --name multi --driver docker-container --use
docker buildx inspect --bootstrap

# On Linux, install QEMU emulators (Docker Desktop already has them)
docker run --privileged --rm tonistiigi/binfmt --install all

# Build both and push to a registry
docker buildx build \
  --platform linux/amd64,linux/arm64 \
  -t youruser/myapp:1.0 \
  --push .

# Check which platforms a tag contains
docker buildx imagetools inspect youruser/myapp:1.0

# Build for one other platform and load it locally
docker buildx build --platform linux/arm64 -t myapp:arm64 --load .

# Run an image of another architecture (emulated)
docker run --rm --platform linux/arm64 alpine uname -m
```

> If you enable the **containerd image store** (Docker Desktop: Settings → General),
> multi-platform images can also be loaded locally with `--load`.

## 5. Cross-Compiling Instead of Emulating

Emulation through QEMU can be 5-20x slower. For compiled languages, run the build stage
on your native platform and compile *for* the target platform.

BuildKit sets these build args automatically: `BUILDPLATFORM`, `TARGETPLATFORM`,
`TARGETOS`, `TARGETARCH`, `TARGETVARIANT`.

```dockerfile
# syntax=docker/dockerfile:1
FROM --platform=$BUILDPLATFORM golang:1.26-alpine AS build
ARG TARGETOS TARGETARCH
WORKDIR /src
COPY go.mod go.sum ./
RUN --mount=type=cache,target=/go/pkg/mod go mod download
COPY . .
RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH go build -ldflags="-s -w" -o /out/server .

FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /out/server /server
ENTRYPOINT ["/server"]
```

The same idea works for Rust (`--target`), .NET (`-r linux-$TARGETARCH` after mapping `amd64`→`x64`)
and Java (the JAR is platform-independent, so only the runtime stage matters).

## 6. Build Cache: Local, Registry, CI

Fresh CI runners have no cache. Export it and import it on the next run.

```bash
# Registry cache (works anywhere)
docker buildx build \
  --cache-from type=registry,ref=youruser/myapp:buildcache \
  --cache-to   type=registry,ref=youruser/myapp:buildcache,mode=max \
  -t youruser/myapp:1.0 --push .

# GitHub Actions cache backend
docker buildx build --cache-from type=gha --cache-to type=gha,mode=max -t myapp .

# Local directory cache
docker buildx build --cache-to type=local,dest=/tmp/buildcache --cache-from type=local,src=/tmp/buildcache .
```

`mode=max` caches every stage (including build stages), not only the final one.

Manage local build cache:

```bash
docker buildx du                         # how much space the cache uses
docker buildx prune                      # clear unused cache
docker buildx prune --filter until=72h   # clear cache older than 3 days
```

## 7. Build Outputs

A build does not have to produce an image.

```bash
# Extract files from the final stage to a local folder (e.g. compiled binaries)
docker buildx build --output type=local,dest=./out .

# Export as a tarball
docker buildx build --output type=tar,dest=app.tar .
```

Pattern: a stage that holds only the artifacts.

```dockerfile
FROM scratch AS export
COPY --from=build /out/server /
```

```bash
docker buildx build --target export --output type=local,dest=./bin .
```

## 8. Bake: Builds as Code

`docker buildx bake` reads build definitions from a file (HCL, JSON or a Compose file)
and builds several targets in parallel.

`docker-bake.hcl`:

```hcl
variable "TAG" {
  default = "dev"
}

group "default" {
  targets = ["api", "web"]
}

target "api" {
  context    = "./api"
  tags       = ["youruser/api:${TAG}"]
  platforms  = ["linux/amd64", "linux/arm64"]
}

target "web" {
  context    = "./web"
  tags       = ["youruser/web:${TAG}"]
  args       = { NODE_ENV = "production" }
}
```

```bash
docker buildx bake                 # build the default group
docker buildx bake api             # build one target
TAG=1.2.0 docker buildx bake --push
docker buildx bake --print         # show the resolved config without building
```

## 9. Build Checks

Lint a Dockerfile with BuildKit's built-in rules, without building:

```bash
docker build --check .
```

Make warnings fail the build, by adding this to the top of the Dockerfile:

```dockerfile
# syntax=docker/dockerfile:1
# check=error=true
```

---

Previous: [Dockerfile Best Practices](06-dockerfile-best-practices.md) | Next: [Security Hardening](08-security-hardening.md)
