# Security Toolkit

Ready-to-use files for securing Docker hosts, containers and images.
Explanations are in [Docker Security](../docs/14-docker-security.md),
[Image Scanning and Signing](../docs/15-image-scanning-and-signing.md) and
[Security Hardening](../docs/08-security-hardening.md).

| File | What it does |
|------|--------------|
| [audit-containers.sh](audit-containers.sh) | Checks running containers for risky settings (privileged, Docker socket, root, open ports, missing limits). Exits 1 on HIGH findings |
| [verify-and-pull.sh](verify-and-pull.sh) | Verifies an image's cosign signature, then pulls the exact verified digest |
| [ci/build-scan-sign.yml](ci/build-scan-sign.yml) | GitHub Actions: build → scan → push with SBOM/provenance → keyless sign → attest → verify |
| [compose.hardened.yaml](compose.hardened.yaml) | Compose service template with every runtime hardening option |
| [compose.socket-proxy.yaml](compose.socket-proxy.yaml) | Traefik with filtered, read-only Docker API access instead of the raw socket |
| [daemon.json](daemon.json) | Hardened Docker daemon configuration |
| [audit.rules](audit.rules) | auditd rules that log changes to Docker binaries and config (CIS benchmark) |
| [.trivyignore.example](.trivyignore.example) | How to document accepted vulnerabilities, with expiry dates |

## Quick start

```bash
# What is risky on this host right now?
./security/audit-containers.sh

# Is my image vulnerable? (fixable HIGH/CRITICAL only)
docker run --rm -v /var/run/docker.sock:/var/run/docker.sock \
  aquasec/trivy image --severity HIGH,CRITICAL --ignore-unfixed myapp:1.0

# Only deploy what we signed
./security/verify-and-pull.sh ghcr.io/youruser/myapp:1.0 --key cosign.pub
```

### Example audit output

```
== web (nginx:alpine)
   HIGH  runs with --privileged (almost full host access)
   HIGH  Docker socket mounted (rw=true): equals root on the host
   MED   runs as root (no USER in image, no --user)
   MED   port 8080 published on all interfaces (bypasses UFW; bind to 127.0.0.1?)
   MED   no memory limit (--memory)
   LOW   root filesystem is writable (--read-only)
== api (myapp:1.0)
   no findings

Summary: 2 HIGH, 3 MED, 1 LOW across 2 container(s).
```

## Apply the hardened daemon config

```bash
# Merge with your existing /etc/docker/daemon.json if you have one
sudo cp security/daemon.json /etc/docker/daemon.json
sudo dockerd --validate --config-file /etc/docker/daemon.json
sudo systemctl restart docker
```

`icc: false` blocks traffic between containers on the **default** bridge only. Containers on
user-defined networks (all Compose projects) are not affected.

## This repository scans itself

[.github/workflows/security-scan.yml](../.github/workflows/security-scan.yml) runs Trivy on every
push, every pull request and weekly. It fails on HIGH/CRITICAL Dockerfile misconfigurations
and on any leaked secret.
