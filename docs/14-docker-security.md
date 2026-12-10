# 14. Docker Security: The Complete Guide

Container security works in layers. No single setting makes a container safe. Each layer
limits the damage when another one fails. This chapter covers every layer and links to the details.

| Layer | Question it answers | Where |
|-------|--------------------|-------|
| 1. Image | Is what I run free of known holes, and minimal? | [Ch 6](06-dockerfile-best-practices.md), [§2](#2-image-security) |
| 2. Supply chain | Is the image really the one I built, unchanged? | [Ch 15](15-image-scanning-and-signing.md) |
| 3. Build | Can the build leak secrets or pull in malicious code? | [§3](#3-build-security) |
| 4. Runtime | If the app is hacked, how far can the attacker get? | [Ch 8](08-security-hardening.md), [§4](#4-runtime-kernel-isolation-seccomp-apparmor-selinux) |
| 5. Network | Who can talk to the container, and where can it talk to? | [§5](#5-network-security) |
| 6. Secrets | Where do passwords and keys live? | [§6](#6-secrets-management) |
| 7. Daemon and host | Is Docker itself, and the machine it runs on, locked down? | [§7](#7-daemon-and-host-hardening) |
| 8. Detection and response | Will I notice an attack, and what do I do then? | [§8](#8-runtime-detection), [§9](#9-incident-response) |

## Contents

1. [Threat model](#1-threat-model)
2. [Image security](#2-image-security)
3. [Build security](#3-build-security)
4. [Runtime: kernel isolation, seccomp, AppArmor, SELinux](#4-runtime-kernel-isolation-seccomp-apparmor-selinux)
5. [Network security](#5-network-security)
6. [Secrets management](#6-secrets-management)
7. [Daemon and host hardening](#7-daemon-and-host-hardening)
8. [Runtime detection](#8-runtime-detection)
9. [Incident response](#9-incident-response)
10. [Audit what is running now](#10-audit-what-is-running-now)
11. [Security checklist by phase](#11-security-checklist-by-phase)

## 1. Threat Model

What attackers actually do with containers, and the control that stops each:

| Threat | Example | Main controls |
|--------|---------|---------------|
| Vulnerable dependency | Exploitable CVE in OpenSSL or a library | Scanning, minimal images, regular rebuilds |
| Malicious or tampered image | Typosquatted image on Docker Hub, registry compromise | Trusted sources, digest pinning, signature verification |
| Secret leak | API key in an image layer or `docker inspect` output | BuildKit secrets, secret files, secret scanning |
| Container escape | Kernel or runc bug, `--privileged`, mounted Docker socket | Non-root, dropped capabilities, seccomp, patched host, rootless |
| Lateral movement | Hacked web container connects to the database | Network segmentation, internal networks, least privilege |
| Resource abuse | Crypto miner, fork bomb | CPU, memory and PID limits, detection |
| Exposed services | Database published on `0.0.0.0` | Bind to `127.0.0.1`, no published ports for internal services |
| Docker API exposed | Daemon on TCP 2375 without TLS | SSH or TLS only, never unauthenticated TCP |

Remember: **access to the Docker daemon is root on the host.** That includes membership in the
`docker` group and any container with `/var/run/docker.sock` mounted.

## 2. Image Security

The basics (pin versions, minimal base, non-root, no secrets) are in
[Chapter 6](06-dockerfile-best-practices.md). Additional measures:

### Choose trustworthy bases

- Prefer **Docker Official Images**, **Verified Publisher** images, or hardened minimal images
  (distroless, Chainguard Images, Docker Hardened Images).
- Check the publisher before pulling: `postgres` is official; `postgress` or `user123/postgres` might not be.
- Pin by digest in production, and let a bot (Dependabot, Renovate) open PRs when a new digest is released.

`.github/dependabot.yml` to keep base images updated:

```yaml
version: 2
updates:
  - package-ecosystem: docker
    directory: /
    schedule:
      interval: weekly
```

### Remove what an attacker could use

```dockerfile
# Remove setuid/setgid bits, so no binary can be used to gain privileges
RUN find / -xdev -perm /6000 -type f -exec chmod a-s {} + || true

# In the final stage, don't install shells, compilers, curl or package managers you don't need.
# Distroless images have none of them at all.
```

### Make the app's files read-only to the app

The app user needs to *read* its code, not modify it. Copy files as root-owned, and give
the app user write access only where needed:

```dockerfile
COPY --chown=root:root --chmod=755 . /app
RUN mkdir -p /app/uploads && chown appuser:appuser /app/uploads
USER appuser
```

Combined with `--read-only` at runtime, an attacker can't change the application code.

### Scan everything

Vulnerability, secret and misconfiguration scanning, SBOMs and signing are covered in
[Chapter 15](15-image-scanning-and-signing.md).

## 3. Build Security

| Risk | Fix |
|------|-----|
| Secrets in `ARG`, `ENV` or copied files | `RUN --mount=type=secret` ([Ch 7](07-buildkit-and-multi-platform.md#3-mount-types)) |
| `.env`, `.git`, keys sent in the build context | `.dockerignore` ([Ch 6](06-dockerfile-best-practices.md#7-always-use-a-dockerignore)) |
| `curl https://... \| sh` in a Dockerfile | Download a pinned version, verify its checksum, then run it |
| `ADD https://...` from untrusted URLs | Use `ADD --checksum=sha256:...` or download and verify |
| Floating tags (`FROM node:latest`) | Pin version, ideally digest |
| Unreviewed CI changes pushing images | Branch protection, signed images from CI only |

Verify downloads in a Dockerfile:

```dockerfile
ARG TOOL_VERSION=1.2.3
ARG TOOL_SHA256=0123456789abcdef...   # from the project's release page
RUN curl -fsSLo /tmp/tool.tgz "https://example.com/tool-${TOOL_VERSION}.tgz" \
    && echo "${TOOL_SHA256}  /tmp/tool.tgz" | sha256sum -c - \
    && tar -xzf /tmp/tool.tgz -C /usr/local/bin \
    && rm /tmp/tool.tgz

# Or let BuildKit verify it
ADD --checksum=sha256:0123456789abcdef... https://example.com/tool-1.2.3.tgz /tmp/
```

Check an image's history for leaked values:

```bash
docker history --no-trunc myapp:1.0 | grep -iE "password|token|secret|key"
```

## 4. Runtime: Kernel Isolation, Seccomp, AppArmor, SELinux

[Chapter 8](08-security-hardening.md) covers users, capabilities, read-only filesystems and limits.
These kernel features add more layers:

### Seccomp: filter system calls

Docker applies a default seccomp profile that blocks dozens of dangerous system calls
(for example `mount`, `reboot`, `kexec_load`). Keep it on.

```bash
# Check that seccomp is active
docker info --format '{{.SecurityOptions}}'
docker exec web grep Seccomp /proc/1/status   # 2 = filtering

# Use a custom, stricter profile (start from Docker's default and remove calls)
docker run --security-opt seccomp=./seccomp-profile.json myapp

# NEVER in production
docker run --security-opt seccomp=unconfined myapp
```

Docker's default profile: <https://github.com/moby/moby/blob/master/profiles/seccomp/default.json>

### AppArmor (Debian, Ubuntu) and SELinux (RHEL, Fedora)

```bash
# AppArmor: docker-default profile is applied automatically
docker inspect -f '{{.AppArmorProfile}}' web

# Load and use a custom profile
sudo apparmor_parser -r -W ./my-profile
docker run --security-opt apparmor=my-profile myapp

# SELinux: relabel bind mounts so the container may access them
docker run -v "$(pwd)/data:/data:Z" myapp   # private to this container
docker run -v "$(pwd)/data:/data:z" myapp   # shared between containers
```

Never disable these (`apparmor=unconfined`, `label=disable`) to "fix" a permission error. Fix the label or profile instead.

### Stronger isolation for untrusted code

If you run code you don't trust (user uploads, CI jobs from forks, multi-tenant workloads),
namespaces are not enough. Use a sandboxed runtime:

| Runtime | How it isolates | Use |
|---------|-----------------|-----|
| **gVisor** (`runsc`) | User-space kernel intercepts system calls | `docker run --runtime=runsc` |
| **Kata Containers** | Each container in a lightweight VM | Strong isolation, VM-level |
| **Sysbox** | Rootless containers that can run Docker or systemd inside | Dev environments, CI |

### Keep runc and the kernel updated

Container escapes are usually runc or kernel bugs, for example CVE-2019-5736 (runc overwrite)
and CVE-2024-21626 ("Leaky Vessels"). Update Docker Engine, containerd, runc and the host
kernel promptly:

```bash
docker version            # Engine, containerd and runc versions
sudo apt-get update && sudo apt-get install --only-upgrade docker-ce docker-ce-cli containerd.io
```

## 5. Network Security

| Measure | How |
|---------|-----|
| Publish only the reverse proxy | Other services have no `ports:` |
| Bind admin and debug ports to localhost | `-p 127.0.0.1:8081:8080` |
| Segment networks | Separate `frontend` and `backend` networks ([Ch 9](09-compose-advanced.md#7-networks-in-compose)) |
| Block internet access for internal services | `networks: { backend: { internal: true } }` |
| Block traffic between unrelated containers on the default bridge | `"icc": false` in `daemon.json` (user-defined networks are not affected) |
| Mind the firewall bypass | Published ports skip UFW/firewalld ([Ch 8](08-security-hardening.md#6-published-ports-and-the-firewall)) |
| Encrypt service-to-service traffic | TLS in the app, or a reverse proxy/service mesh |
| Rate-limit and terminate TLS at the edge | Traefik, Caddy or nginx in front |

Limit **outgoing** traffic too. A hacked container that can't reach the internet can't download
tools or send data out. Put services on `internal: true` networks and give only those that need
it (e.g. to call a payment API) a second, non-internal network.

## 6. Secrets Management

From worst to best:

| Method | Visible in | Verdict |
|--------|------------|---------|
| Hardcoded in code or Dockerfile | Git history, image layers | Never |
| `ENV` / `ARG` in Dockerfile | `docker history`, image config | Never |
| `-e PASSWORD=...` on the command line | Shell history, `docker inspect`, `ps` on host | Avoid |
| `--env-file .env` | `docker inspect`, `/proc/*/environ` | OK for development |
| Compose/Swarm secrets (files in `/run/secrets`) | Only inside the container | Good ([Ch 8](08-security-hardening.md#7-secrets-at-runtime)) |
| Secrets manager (Vault, AWS/GCP/Azure secret stores) | Fetched at runtime, rotated, audited | Best for production |

Keep secrets out of Git:

```bash
# Scan the repository and an image for leaked secrets
docker run --rm -v "$PWD:/repo:ro" aquasec/trivy fs --scanners secret /repo
docker run --rm -v /var/run/docker.sock:/var/run/docker.sock aquasec/trivy image --scanners secret myapp:1.0

# Gitleaks: scan the full Git history
docker run --rm -v "$PWD:/repo" zricethezav/gitleaks:latest detect --source /repo
```

If a secret was ever committed or baked into a pushed image, **rotate it**. Deleting it isn't enough.

## 7. Daemon and Host Hardening

### Who can use Docker

- Everyone in the `docker` group is effectively root. Keep it small, or use rootless Docker ([Ch 8](08-security-hardening.md#9-rootless-docker-and-user-namespaces)).
- Use a dedicated, minimal host OS for containers and keep it patched.

### Hardened `daemon.json`

A ready file is in [security/daemon.json](../security/daemon.json):

```json
{
  "icc": false,
  "no-new-privileges": true,
  "userland-proxy": false,
  "live-restore": true,
  "log-driver": "json-file",
  "log-opts": { "max-size": "10m", "max-file": "3" },
  "default-ulimits": {
    "nofile": { "Name": "nofile", "Soft": 65536, "Hard": 65536 }
  }
}
```

| Setting | Effect |
|---------|--------|
| `icc: false` | Containers on the default bridge can't talk to each other |
| `no-new-privileges: true` | Applies `no-new-privileges` to every container by default |
| `userland-proxy: false` | Uses iptables instead of a proxy process for published ports |
| `live-restore: true` | Containers survive daemon restarts (safer upgrades) |
| `log-opts` | Stops logs from filling the disk (a denial-of-service risk) |
| `userns-remap: "default"` | Optional: container root maps to an unprivileged host user. Breaks some bind-mount setups, so test first |

### Remote access to the daemon

```bash
# Good: over SSH, no open port
docker -H ssh://admin@server ps

# If TCP is required: TLS with client certificates on 2376, never plain 2375
dockerd --tlsverify --tlscacert=ca.pem --tlscert=server-cert.pem --tlskey=server-key.pem -H=0.0.0.0:2376
```

### Docker socket access for tools

Tools like Traefik, Portainer or Watchtower want `/var/run/docker.sock`. Give them a
filtering proxy instead, which allows only the API calls they need:
[security/compose.socket-proxy.yaml](../security/compose.socket-proxy.yaml).

### Audit Docker files on the host

Log every change to Docker's binaries and configuration with auditd:
[security/audit.rules](../security/audit.rules).

```bash
sudo cp security/audit.rules /etc/audit/rules.d/docker.rules
sudo augenrules --load
sudo ausearch -k docker | tail
```

### Benchmark the host

```bash
git clone https://github.com/docker/docker-bench-security.git
cd docker-bench-security && sudo sh docker-bench-security.sh
```

It checks the host, daemon, images and running containers against the CIS Docker Benchmark.

## 8. Runtime Detection

Prevention fails sometimes. Detection tells you when.

[Falco](https://falco.org/) watches system calls and alerts on suspicious behavior, such as a
shell opened in a container, a write below `/etc`, or an unexpected outbound connection.

```bash
docker run --rm -it --name falco --privileged \
  -v /var/run/docker.sock:/host/var/run/docker.sock \
  -v /proc:/host/proc:ro -v /etc:/host/etc:ro \
  falcosecurity/falco:latest
```

Then, in another terminal, trigger a default rule:

```bash
docker exec -it web sh     # Falco logs: "Terminal shell in container"
```

Simple signals you can watch without extra tools:

```bash
docker events --filter event=exec_start     # someone exec'd into a container
docker events --filter event=oom            # memory exhaustion
docker stats --no-stream                    # sudden CPU usage (miners)
docker diff CONTAINER                       # unexpected new files
```

## 9. Incident Response

If you suspect a container is compromised, **preserve evidence first**, then contain.

```bash
C=suspicious-container

# 1. Freeze it: processes stop, but memory and state are kept
docker pause $C

# 2. Cut its network access (repeat for each network)
docker network disconnect mynet $C

# 3. Collect evidence
mkdir -p ir && cd ir
docker inspect $C > inspect.json
docker logs --timestamps $C > logs.txt 2>&1
docker diff $C > diff.txt                  # files added/changed since start
docker top $C > processes.txt
docker export $C > filesystem.tar          # full filesystem
docker commit $C evidence/$C:$(date +%s)   # snapshot as an image
docker image inspect "$(docker inspect -f '{{.Image}}' $C)" > image.json
sha256sum * > checksums.txt

# 4. Then stop and replace it with a clean, patched image
docker stop $C
```

Afterwards: find the entry point (vulnerable dependency? leaked credential?), rotate every secret
the container could read, scan the image, and check other containers built from the same image.

## 10. Audit What Is Running Now

[security/audit-containers.sh](../security/audit-containers.sh) checks every running container
for risky settings: root user, `--privileged`, added capabilities, Docker socket mounts,
host network/PID, ports published on all interfaces, writable root filesystem, and missing
memory limits.

```bash
./security/audit-containers.sh
```

## 11. Security Checklist by Phase

### Build

- [ ] Base image from a trusted publisher, pinned (digest in production), updated by a bot
- [ ] Multi-stage build; final stage has no compilers, shells or package managers you don't need
- [ ] Runs as non-root; app files not writable by the app user
- [ ] No secrets in layers, `ARG` or `ENV`; `.dockerignore` excludes `.env`, `.git`, keys
- [ ] Downloads verified by checksum; no `curl | sh`
- [ ] Dockerfile linted (Hadolint, `docker build --check`, `trivy config`)

### Ship

- [ ] Image scanned for vulnerabilities and secrets; CI fails on HIGH/CRITICAL fixable CVEs
- [ ] SBOM and provenance attached
- [ ] Image signed in CI; signature verified before deploy
- [ ] Deploys reference an immutable digest

### Run

- [ ] `--cap-drop ALL`, `no-new-privileges`, read-only root filesystem
- [ ] CPU, memory and PID limits
- [ ] Seccomp and AppArmor/SELinux enabled (never `unconfined`)
- [ ] No `--privileged`, host namespaces or Docker socket mounts
- [ ] Only the reverse proxy publishes ports; internal networks for back-end services
- [ ] Secrets as files or from a secrets manager

### Host

- [ ] Docker Engine, runc and kernel patched
- [ ] `docker` group limited, or rootless Docker
- [ ] Daemon not exposed over unauthenticated TCP
- [ ] Hardened `daemon.json`; auditd rules for Docker files
- [ ] Docker Bench run; findings reviewed

### Operate

- [ ] Images rebuilt and rescanned regularly, even without code changes
- [ ] Runtime detection (Falco) or at least alerts on `exec`, OOM and CPU spikes
- [ ] Incident response steps written down and practiced

---

Previous: [Hands-On Labs](13-hands-on-labs.md) | Next: [Image Scanning and Signing](15-image-scanning-and-signing.md)
