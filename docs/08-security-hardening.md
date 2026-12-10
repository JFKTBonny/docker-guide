# 8. Security Hardening

[Chapter 6](06-dockerfile-best-practices.md) covers secure *images*. This chapter covers
secure *containers* and *hosts*: how you run them.

For the full picture (threat model, seccomp/AppArmor, daemon hardening, detection, incident response),
see [Docker Security](14-docker-security.md). For scanning and signing in depth, see
[Image Scanning and Signing](15-image-scanning-and-signing.md). Ready-made files are in [security/](../security).

## Contents

1. [The hardened `docker run`](#1-the-hardened-docker-run)
2. [The same in Compose](#2-the-same-in-compose)
3. [Linux capabilities](#3-linux-capabilities)
4. [Read-only filesystem](#4-read-only-filesystem)
5. [Resource limits](#5-resource-limits)
6. [Published ports and the firewall](#6-published-ports-and-the-firewall)
7. [Secrets at runtime](#7-secrets-at-runtime)
8. [Never do this](#8-never-do-this)
9. [Rootless Docker and user namespaces](#9-rootless-docker-and-user-namespaces)
10. [Supply chain: scan, SBOM, sign](#10-supply-chain-scan-sbom-sign)
11. [Audit a host](#11-audit-a-host)
12. [Checklist](#checklist)

## 1. The Hardened `docker run`

```bash
docker run -d --name api \
  --user 10001:10001 \
  --read-only \
  --tmpfs /tmp:rw,noexec,nosuid,size=64m \
  --cap-drop ALL \
  --security-opt no-new-privileges:true \
  --memory 512m --memory-swap 512m \
  --cpus 1.0 \
  --pids-limit 200 \
  --restart on-failure:5 \
  -p 127.0.0.1:8080:8080 \
  myapp:1.0
```

| Flag | What it prevents |
|------|------------------|
| `--user` | Running as root inside the container |
| `--read-only` | Attackers writing or modifying files |
| `--tmpfs` | Gives the app a writable scratch area in memory only |
| `--cap-drop ALL` | Using kernel privileges the app never needs |
| `no-new-privileges` | Gaining privileges via setuid binaries (`sudo`, `su`) |
| `--memory`, `--cpus`, `--pids-limit` | One container starving the host (or a fork bomb) |
| `127.0.0.1:` | Exposing the port to the whole network |

## 2. The Same in Compose

```yaml
services:
  api:
    image: myapp:1.0
    user: "10001:10001"
    read_only: true
    tmpfs:
      - /tmp:rw,noexec,nosuid,size=64m
    cap_drop: [ALL]
    security_opt:
      - no-new-privileges:true
    deploy:
      resources:
        limits:
          cpus: "1.0"
          memory: 512M
          pids: 200     # with a deploy block, set the PID limit here, not with pids_limit
    ports:
      - "127.0.0.1:8080:8080"
    restart: on-failure
```

## 3. Linux Capabilities

Root in a container has a reduced set of capabilities by default. Drop all, add back only what is needed.

| Capability | Needed when |
|------------|-------------|
| `NET_BIND_SERVICE` | Binding to ports below 1024 as non-root (better: listen on 8080) |
| `CHOWN`, `SETUID`, `SETGID` | Images that start as root, then switch user (nginx, postgres entrypoints) |
| `NET_ADMIN` | VPNs, changing network config |
| `SYS_PTRACE` | Debuggers and profilers |

```bash
docker run --cap-drop ALL --cap-add NET_BIND_SERVICE -p 80:80 myapp

# See which capabilities a running container has
docker exec web sh -c 'grep Cap /proc/1/status'
# Decode the hex value (needs libcap tools on the host)
capsh --decode=00000000a80425fb
```

## 4. Read-Only Filesystem

Find what the app writes before turning on `--read-only`:

```bash
docker run -d --name probe myapp:1.0
# ...use the app for a while...
docker diff probe      # A = added, C = changed, D = deleted
```

Then give it exactly those paths as `tmpfs` (temporary) or volumes (persistent).

Common writable paths: `/tmp`, `/var/run`, `/var/cache/nginx` (nginx), `/app/.next/cache` (Next.js).

## 5. Resource Limits

Without limits, one container can use all host memory and CPU.

```bash
# Memory: hard limit; swap equal to memory means "no swap"
docker run -m 512m --memory-swap 512m myapp

# CPU: at most 1.5 cores
docker run --cpus 1.5 myapp

# Change limits of a running container
docker update --memory 1g --memory-swap 1g --cpus 2 api

# Check if a container was killed for running out of memory
docker inspect -f '{{.State.OOMKilled}}' api
```

Runtimes that size themselves from available memory (JVM, Node) need hints:

```bash
# Java 10+ reads the container limit; tune the heap share
docker run -m 1g -e JAVA_TOOL_OPTIONS="-XX:MaxRAMPercentage=75" myjavaapp

# Node: set the heap below the container limit
docker run -m 1g -e NODE_OPTIONS="--max-old-space-size=768" mynodeapp
```

## 6. Published Ports and the Firewall

> **Important:** on Linux, Docker writes its own iptables rules. Ports published with
> `-p 5432:5432` are reachable from outside **even if UFW or firewalld blocks them**.

Fixes, from simplest to most flexible:

```bash
# 1. Publish only on localhost (reach it via SSH tunnel or a reverse proxy)
docker run -p 127.0.0.1:5432:5432 postgres:16

# 2. Don't publish at all: other containers reach it over a Docker network
docker run --network backend postgres:16
```

3. Add rules to the `DOCKER-USER` iptables chain, which Docker evaluates before its own rules.

Rule of thumb: **only the reverse proxy publishes ports**. Databases, caches and internal APIs never do.

## 7. Secrets at Runtime

Environment variables are visible in `docker inspect`, in `/proc`, and often in crash logs.
Files are safer.

Compose secrets (mounted at `/run/secrets/<name>`):

```yaml
services:
  db:
    image: postgres:16-alpine
    environment:
      POSTGRES_PASSWORD_FILE: /run/secrets/db_password
    secrets:
      - db_password

secrets:
  db_password:
    file: ./secrets/db_password.txt
```

Many official images (postgres, mysql, mariadb) support the `*_FILE` convention.
For your own app, read the secret from the file at startup.

Keep `./secrets/` in `.gitignore`.

## 8. Never Do This

| Don't | Why |
|-------|-----|
| `--privileged` | Gives the container almost full control of the host |
| `-v /var/run/docker.sock:/var/run/docker.sock` | Access to the socket **is root on the host**. If you must (Traefik, CI agents), mount read-only and use a socket proxy |
| `-v /:/host` | Exposes the whole host filesystem |
| `--network host` in production | Removes network isolation |
| `--pid host` | Container can see and signal every host process |
| Exposing the daemon on TCP `2375` | Unauthenticated remote root. Use SSH (`DOCKER_HOST=ssh://user@host`) or TLS on `2376` |
| Running random images | Check the publisher, use official or verified images, pin by digest |

## 9. Rootless Docker and User Namespaces

**Rootless mode** runs the Docker daemon itself as a normal user. A container escape
gives the attacker only that user's rights.

```bash
# Install (Debian/Ubuntu: needs the docker-ce-rootless-extras and uidmap packages)
dockerd-rootless-setuptool.sh install
export DOCKER_HOST=unix://$XDG_RUNTIME_DIR/docker.sock
docker info | grep -i rootless
```

Limitations: no ports below 1024 by default, some storage and network drivers are unavailable.

**User namespace remapping** keeps the normal daemon but maps container root to an
unprivileged host UID. In `/etc/docker/daemon.json`:

```json
{
  "userns-remap": "default"
}
```

## 10. Supply Chain: Scan, SBOM, Sign

```bash
# Scan for CVEs; fail CI on HIGH or CRITICAL
docker run --rm -v /var/run/docker.sock:/var/run/docker.sock \
  aquasec/trivy image --severity HIGH,CRITICAL --exit-code 1 myapp:1.0

# Docker Scout
docker scout cves myapp:1.0
docker scout recommendations myapp:1.0   # suggests better base images

# Attach an SBOM and build provenance to the image
docker buildx build --sbom=true --provenance=mode=max -t youruser/myapp:1.0 --push .

# Read them back
docker buildx imagetools inspect youruser/myapp:1.0 --format '{{json .SBOM}}'

# Sign and verify with Sigstore cosign (keyless, via OIDC login)
cosign sign youruser/myapp@sha256:DIGEST
cosign verify youruser/myapp@sha256:DIGEST \
  --certificate-identity you@example.com \
  --certificate-oidc-issuer https://github.com/login/oauth
```

Rebuild images regularly (weekly is common) so base image security fixes are picked up,
even when your code has not changed.

Full guide, including triage, ignore files, keyless signing, attestations and verifying before
deploy: [Image Scanning and Signing](15-image-scanning-and-signing.md).

## 11. Audit a Host

[Docker Bench for Security](https://github.com/docker/docker-bench-security) checks a host
against the CIS Docker Benchmark:

```bash
git clone https://github.com/docker/docker-bench-security.git
cd docker-bench-security
sudo sh docker-bench-security.sh
```

## Checklist

- [ ] Containers run as a non-root user
- [ ] `--cap-drop ALL`, only required capabilities added back
- [ ] `no-new-privileges` set
- [ ] Root filesystem read-only, writable paths as `tmpfs` or volumes
- [ ] Memory, CPU and PID limits set
- [ ] Only the reverse proxy publishes ports; internal ports bound to `127.0.0.1` or not published
- [ ] Secrets passed as files, not environment variables or image layers
- [ ] No `--privileged`, no Docker socket mounts (or only through a proxy)
- [ ] Images scanned in CI, rebuilt regularly
- [ ] Daemon not exposed over unauthenticated TCP
- [ ] Running containers audited: `./security/audit-containers.sh`

---

Previous: [BuildKit and Multi-Platform](07-buildkit-and-multi-platform.md) | Next: [Advanced Compose](09-compose-advanced.md)
