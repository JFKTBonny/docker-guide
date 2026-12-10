# Docker Cheatsheet

One page of the commands you use daily. Details and explanations are in [docs/](docs).

## Containers

```bash
docker run -d --name web -p 8080:80 nginx:alpine     # run in background, host 8080 -> container 80
docker run --rm -it ubuntu:24.04 bash                # throwaway interactive container
docker run --rm -it --entrypoint sh myapp:1.0        # shell instead of the app (debug crashes)
docker ps / docker ps -a                             # running / all
docker logs -f --tail 100 web                        # follow last 100 lines
docker exec -it web sh                               # shell into running container
docker stop web && docker rm web                     # stop and remove
docker rm -f web                                     # force remove
docker restart web
docker stats --no-stream                             # CPU / memory snapshot
docker cp web:/path/file .                           # copy out (reverse args to copy in)
docker inspect -f '{{.State.ExitCode}} {{.State.OOMKilled}}' web   # why did it stop?
```

## Images

```bash
docker build -t myapp:1.0 .                          # build
docker build --target test --progress=plain .        # build a stage, full output
docker images                                        # list
docker pull / push youruser/myapp:1.0
docker tag myapp:1.0 youruser/myapp:1.0
docker history myapp:1.0                             # layers and sizes
docker rmi myapp:1.0
docker save myapp:1.0 | ssh host docker load         # copy image to another host
docker init                                          # generate Dockerfile + compose for a project
```

## Volumes and networks

```bash
docker volume create data / ls / inspect data / rm data
docker run -v data:/var/lib/app myapp                # named volume
docker run -v "$(pwd)":/app:ro myapp                 # bind mount, read-only
docker network create mynet
docker run --network mynet --name db postgres:16     # reachable as "db" on mynet
docker network connect mynet web
```

## Compose

```bash
docker compose up -d                                 # start
docker compose up -d --build                         # rebuild and start
docker compose up --watch                            # live sync code in dev
docker compose up -d --wait                          # start, wait for healthy
docker compose ps / logs -f app / exec app sh
docker compose run --rm app npm test                 # one-off command
docker compose --profile tools up -d                 # include optional services
docker compose config                                # show final merged config
docker compose down                                  # stop (keep volumes)
docker compose down -v                               # stop AND delete volumes
```

## Cleanup

```bash
docker system df                                     # what uses space
docker system prune                                  # stopped containers, dangling images, unused networks, build cache
docker system prune -a                               # also all unused images
docker builder prune                                 # build cache only
docker volume prune                                  # unused volumes: DELETES DATA
```

## Build for other CPUs

```bash
docker buildx create --name multi --driver docker-container --use
docker buildx build --platform linux/amd64,linux/arm64 -t youruser/app:1.0 --push .
docker buildx imagetools inspect youruser/app:1.0
```

## Hardened run

```bash
docker run -d --user 10001:10001 --read-only --tmpfs /tmp \
  --cap-drop ALL --security-opt no-new-privileges:true \
  --memory 512m --cpus 1 --pids-limit 200 \
  -p 127.0.0.1:8080:8080 myapp:1.0
```

## Lint

```bash
docker build --check .                               # BuildKit lint
docker run --rm -i hadolint/hadolint < Dockerfile    # Hadolint
trivy config .                                       # Dockerfile misconfigurations
```

## Scan

```bash
trivy image --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 myapp:1.0   # CI gate
trivy image --scanners secret myapp:1.0              # leaked secrets in layers
trivy fs --scanners vuln,secret .                    # source + lockfiles
grype myapp:1.0 --fail-on high --only-fixed          # second opinion
docker scout cves --only-severity critical,high myapp:1.0
docker scout recommendations myapp:1.0               # better base image
```

## SBOM, sign, verify

```bash
docker buildx build --sbom=true --provenance=mode=max -t IMG --push .
syft IMG -o spdx-json=sbom.spdx.json && grype sbom:./sbom.spdx.json
cosign generate-key-pair
cosign sign --key cosign.key IMG@sha256:DIGEST
cosign verify --key cosign.pub IMG@sha256:DIGEST
cosign verify IMG@sha256:DIGEST --certificate-identity ID --certificate-oidc-issuer ISSUER   # keyless
cosign attest --key cosign.key --type spdxjson --predicate sbom.spdx.json IMG@sha256:DIGEST
cosign tree IMG@sha256:DIGEST                        # what is attached
./security/verify-and-pull.sh IMG:TAG --key cosign.pub
```

## Audit and respond

```bash
./security/audit-containers.sh                       # risky settings in running containers
docker pause C && docker network disconnect NET C    # contain a suspicious container
docker diff C; docker export C > evidence.tar        # collect evidence before removing
```

## Format strings worth memorizing

```bash
docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' web
docker inspect -f '{{json .State.Health}}' web | jq
docker inspect -f '{{.LogPath}}' web
```

## Exit codes

`0` done · `1` app error · `125` docker error · `126` not executable · `127` not found ·
`137` killed / OOM · `139` segfault · `143` stopped by SIGTERM

## Dockerfile skeleton

```dockerfile
# syntax=docker/dockerfile:1
FROM node:24-alpine AS build
WORKDIR /app
COPY package*.json ./
RUN --mount=type=cache,target=/root/.npm npm ci
COPY . .
RUN npm run build

FROM node:24-alpine
WORKDIR /app
ENV NODE_ENV=production
COPY package*.json ./
RUN npm ci --omit=dev
COPY --from=build --chown=node:node /app/dist ./dist
USER node
EXPOSE 3000
HEALTHCHECK CMD wget -qO- http://localhost:3000/health || exit 1
CMD ["node", "dist/server.js"]
```

## Shell shortcuts

`source scripts/docker-aliases.sh` gives you `dps`, `dsh`, `dwhy`, `dip`, `dnet`, `dclean`, `dscan`, `daudit` and more. Run `dhelp` to list them.
