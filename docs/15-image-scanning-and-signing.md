# 15. Image Scanning and Signing

Two questions every image must answer before it runs in production:

1. **Is it safe?** → *Scanning*: known vulnerabilities, leaked secrets, misconfigurations.
2. **Is it authentic?** → *Signing*: was it built by our pipeline, and has nobody changed it since?

```
 build ──► scan ──► SBOM ──► sign ──► push ──► verify ──► deploy
           fail on    list of   prove        refuse
           HIGH/CRIT  contents  origin       unsigned
```

## Contents

1. [What to scan for](#1-what-to-scan-for)
2. [Trivy](#2-trivy)
3. [Grype and Syft](#3-grype-and-syft)
4. [Docker Scout](#4-docker-scout)
5. [Handling findings: triage, ignore, fix](#5-handling-findings-triage-ignore-fix)
6. [SBOMs: know what is inside](#6-sboms-know-what-is-inside)
7. [Why sign images](#7-why-sign-images)
8. [Signing with cosign: key pair](#8-signing-with-cosign-key-pair)
9. [Signing with cosign: keyless](#9-signing-with-cosign-keyless)
10. [Attestations: signed SBOMs and provenance](#10-attestations-signed-sboms-and-provenance)
11. [GitHub artifact attestations](#11-github-artifact-attestations)
12. [Verify before you deploy](#12-verify-before-you-deploy)
13. [A complete CI pipeline](#13-a-complete-ci-pipeline)
14. [Other tools: Notation, Docker Content Trust](#14-other-tools-notation-docker-content-trust)
15. [Cheatsheet](#15-cheatsheet)

## 1. What to Scan For

| Scan | Finds | Scan what | Tools |
|------|-------|-----------|-------|
| **Vulnerabilities** | Known CVEs in OS packages and app dependencies | Images, SBOMs, lockfiles | Trivy, Grype, Docker Scout |
| **Secrets** | API keys, passwords, private keys | Images, source code, Git history | Trivy, Gitleaks |
| **Misconfigurations** | Root user, `ADD` from URLs, missing `HEALTHCHECK`, risky Compose/K8s settings | Dockerfiles, Compose, K8s YAML | Trivy `config`, Hadolint, `docker build --check` |
| **Licenses** | GPL code in proprietary products | Images, SBOMs | Trivy, Syft |

Scan at three moments:

1. **In CI, on every build.** Fail the build on serious findings.
2. **In the registry, continuously.** New CVEs are published every day for images that were clean yesterday.
3. **Before deploy.** Verify the signature, and that the scan passed.

## 2. Trivy

[Trivy](https://trivy.dev/) scans images, filesystems, Git repos, SBOMs and config files.
Run it as a container, or install the binary (`brew install trivy`, apt/rpm packages).

```bash
# Run as a container. A named volume keeps the vulnerability DB between runs (much faster)
alias trivy='docker run --rm -v /var/run/docker.sock:/var/run/docker.sock -v trivy-cache:/root/.cache -v "$PWD:/work" -w /work aquasec/trivy:latest'
```

### Scan an image

```bash
trivy image myapp:1.0

# Only what matters, and only what you can fix
trivy image --severity HIGH,CRITICAL --ignore-unfixed myapp:1.0

# Fail CI if anything HIGH or CRITICAL is found
trivy image --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 myapp:1.0

# Vulnerabilities + secrets + misconfigurations in one pass
trivy image --scanners vuln,secret,misconfig myapp:1.0

# Only OS packages, or only app libraries (npm, pip, Maven...)
trivy image --pkg-types os myapp:1.0
trivy image --pkg-types library myapp:1.0

# Scan an image saved as a tar file (no daemon needed)
docker save myapp:1.0 -o myapp.tar
trivy image --input myapp.tar

# Scan an image in a registry without pulling it into Docker
trivy image ghcr.io/youruser/myapp:1.0
```

### Scan source code and config

```bash
trivy fs .                                  # dependencies from lockfiles, before building
trivy fs --scanners secret .                # leaked secrets in the repo
trivy config .                              # Dockerfiles, Compose, Kubernetes, Terraform
trivy config --severity HIGH,CRITICAL --exit-code 1 .
```

This repository runs `trivy config` and `trivy fs --scanners secret` in CI:
[.github/workflows/security-scan.yml](../.github/workflows/security-scan.yml).

### Output formats

```bash
trivy image --format json -o report.json myapp:1.0
trivy image --format sarif -o trivy.sarif myapp:1.0          # GitHub code scanning
trivy image --format cyclonedx -o sbom.cdx.json myapp:1.0    # SBOM
trivy image --format table --dependency-tree myapp:1.0       # which package pulled in the vulnerable one
```

## 3. Grype and Syft

[Syft](https://github.com/anchore/syft) generates SBOMs; [Grype](https://github.com/anchore/grype)
scans images or SBOMs for vulnerabilities. Use them as a second opinion: different scanners use
different databases and **regularly disagree**.

```bash
# Scan an image (local Docker or registry)
docker run --rm -v /var/run/docker.sock:/var/run/docker.sock anchore/grype:latest myapp:1.0

# Fail on HIGH or worse; show only fixable
grype myapp:1.0 --fail-on high --only-fixed

# Generate an SBOM once, scan it many times (fast, no image pull)
syft myapp:1.0 -o spdx-json=sbom.spdx.json
syft myapp:1.0 -o cyclonedx-json=sbom.cdx.json
grype sbom:./sbom.spdx.json
```

> **Tip:** scan an SBOM with the tool family that made it: Syft SBOMs with Grype, Trivy SBOMs with Trivy.
> Trivy may report a Syft SBOM as "Not scanned" because it can't detect the OS from it.

## 4. Docker Scout

Built into the Docker CLI (needs `docker login`). Strong at suggesting a better base image.

```bash
docker scout quickview myapp:1.0                    # summary of vulnerabilities by severity
docker scout cves myapp:1.0                         # full list
docker scout cves --only-severity critical,high --only-fixed myapp:1.0
docker scout cves --exit-code --only-severity critical,high myapp:1.0   # fail CI
docker scout recommendations myapp:1.0              # base image upgrades that remove CVEs
docker scout compare myapp:2.0 --to myapp:1.0       # what changed between two versions
docker scout sbom myapp:1.0                         # list packages
```

## 5. Handling Findings: Triage, Ignore, Fix

A scan with 200 findings that nobody reads protects nothing. Triage:

| Finding | Action |
|---------|--------|
| Fix available, in the base image | Rebuild with `--pull`, or move to a newer base tag |
| Fix available, in your dependencies | Upgrade the package; update the lockfile |
| No fix available yet | Use `--ignore-unfixed` in CI; track it; rebuild when a fix appears |
| In a package you don't need | Remove it (smaller image, fewer CVEs). Consider distroless |
| Not exploitable in your setup | Ignore it explicitly, **with a reason and an expiry date** |

Fix fastest by attacking the base image first. It is usually the source of most findings:

```bash
docker scout recommendations myapp:1.0
# Compare, for example: python:3.12 → python:3.12-slim → distroless
```

### Ignore file with reasons and expiry

`.trivyignore`:

```
# Not reachable: we don't use the affected XML parser feature. Review by 2027-03-31.
CVE-2026-12345 exp:2027-03-31

# Test fixture, not a real key
generic-private-key
```

Grype: `.grype.yaml`

```yaml
ignore:
  - vulnerability: CVE-2026-12345
    reason: not reachable, reviewed 2026-12-10
```

Never ignore findings without a written reason. Expired entries make the finding come back for review.

## 6. SBOMs: Know What Is Inside

An **SBOM** (Software Bill of Materials) lists every package and version in an image.
When the next Log4Shell happens, you search your SBOMs instead of rescanning everything.

| Format | Used by |
|--------|---------|
| **SPDX** (JSON) | Linux Foundation standard; Docker BuildKit, Syft, GitHub |
| **CycloneDX** (JSON) | OWASP standard; Trivy, Syft, many security tools |

Three ways to produce one:

```bash
# 1. BuildKit attaches it to the image during the build (stored in the registry with the image)
docker buildx build --sbom=true --provenance=mode=max -t youruser/myapp:1.0 --push .
docker buildx imagetools inspect youruser/myapp:1.0 --format '{{json .SBOM.SPDX}}' > sbom.spdx.json

# 2. Syft or Trivy, as a file
syft youruser/myapp:1.0 -o spdx-json=sbom.spdx.json
trivy image --format cyclonedx -o sbom.cdx.json youruser/myapp:1.0

# 3. Docker Scout
docker scout sbom --format spdx -o sbom.spdx.json myapp:1.0
```

Find whether any image contains a package:

```bash
jq -r '.packages[] | "\(.name) \(.versionInfo)"' sbom.spdx.json | grep -i log4j
```

> BuildKit attestations are kept when you `--push`. A plain `--load` into the classic image store drops them.

## 7. Why Sign Images

A tag like `myapp:1.0` is just a pointer, and anyone with push access can move it. A signature
proves that a specific image **digest** was approved by a specific **identity** (a key, or your CI workflow).

It protects against:

- A compromised registry or registry account pushing a malicious image under your tag
- A developer pushing an image built on their laptop, bypassing CI and its scans
- Man-in-the-middle tampering between registry and server

Always sign and verify by **digest** (`@sha256:...`), never by tag.

```bash
# Get the digest of a pushed image
docker buildx imagetools inspect youruser/myapp:1.0 --format '{{json .Manifest}}' | jq -r .digest
# or after a push
docker inspect --format '{{index .RepoDigests 0}}' youruser/myapp:1.0
```

## 8. Signing with cosign: Key Pair

[cosign](https://github.com/sigstore/cosign) (Sigstore) stores signatures in the same registry,
next to the image. No extra server needed. Install: `brew install cosign`, the release binary, or
the container `ghcr.io/sigstore/cosign/cosign`.

```bash
# 1. Create a key pair (asks for a password to encrypt the private key)
cosign generate-key-pair
#   cosign.key  → private: keep secret (CI secret store, KMS). Never commit it
#   cosign.pub  → public: share it, commit it, give it to the deploy servers

# 2. Sign an image by digest
cosign sign --key cosign.key youruser/myapp@sha256:DIGEST

# 3. Verify (exit code 0 = valid, non-zero = missing or wrong signature)
cosign verify --key cosign.pub youruser/myapp@sha256:DIGEST

# Show signatures and attestations stored for an image
cosign tree youruser/myapp@sha256:DIGEST
```

In CI, pass the password as `COSIGN_PASSWORD` and the key from a secret. Or keep the key in a
cloud KMS so it never leaves it:

```bash
cosign generate-key-pair --kms awskms:///alias/cosign
cosign sign --key awskms:///alias/cosign youruser/myapp@sha256:DIGEST
# Also: gcpkms://, azurekms://, hashivault://
```

Add annotations to record what was approved:

```bash
cosign sign --key cosign.key -a git_sha=$(git rev-parse HEAD) -a scanned=true youruser/myapp@sha256:DIGEST
cosign verify --key cosign.pub -a scanned=true youruser/myapp@sha256:DIGEST
```

### Transparency log

By default, cosign also records each signature in **Rekor**, Sigstore's public transparency log.
This makes signatures auditable, but the entry (image digest, identity) is **public**. For private
images where that metadata must stay private, use `--tlog-upload=false` when signing and
`--insecure-ignore-tlog=true` when verifying. You lose the public audit trail, so it's a trade-off.

## 9. Signing with cosign: Keyless

No keys to store, rotate or leak. cosign gets a short-lived certificate from Sigstore's Fulcio CA
for your **identity** (an email via OIDC login, or a CI workflow), and records the signature in Rekor.

```bash
# On a laptop: opens a browser to log in (GitHub, Google or Microsoft)
cosign sign youruser/myapp@sha256:DIGEST

# Verify: you must say WHO is allowed to have signed it
cosign verify youruser/myapp@sha256:DIGEST \
  --certificate-identity you@example.com \
  --certificate-oidc-issuer https://github.com/login/oauth
```

In GitHub Actions (needs `permissions: id-token: write`), the identity is the workflow file:

```bash
cosign verify ghcr.io/youruser/myapp@sha256:DIGEST \
  --certificate-identity "https://github.com/youruser/myapp/.github/workflows/release.yml@refs/heads/main" \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com

# Allow any branch or tag of that workflow
cosign verify ghcr.io/youruser/myapp@sha256:DIGEST \
  --certificate-identity-regexp "^https://github.com/youruser/myapp/.github/workflows/release.yml@refs/(heads|tags)/.*$" \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

> Verifying without `--certificate-identity` would accept a signature from **anyone**. Always pin the identity.

| | Key pair | Keyless |
|-|----------|---------|
| Secrets to manage | Private key + password | None |
| Proves | "Whoever holds the key signed it" | "This person / this CI workflow signed it" |
| Works offline / air-gapped | Yes | Needs Sigstore services (or a private Sigstore) |
| Public record | Optional | Yes (Rekor) |
| Best for | Private infrastructure, air-gapped | Open source, GitHub/GitLab CI |

## 10. Attestations: Signed SBOMs and Provenance

An **attestation** is a signed statement *about* an image: "this is its SBOM", "this is how it was
built", "it passed this scan". Verifying it proves the statement wasn't changed.

```bash
# Attach a signed SBOM
cosign attest --key cosign.key --type spdxjson --predicate sbom.spdx.json youruser/myapp@sha256:DIGEST

# Attach a signed vulnerability scan result
trivy image --format cosign-vuln -o vuln.json youruser/myapp@sha256:DIGEST
cosign attest --key cosign.key --type vuln --predicate vuln.json youruser/myapp@sha256:DIGEST

# Verify an attestation, and read it
cosign verify-attestation --key cosign.pub --type spdxjson youruser/myapp@sha256:DIGEST \
  | jq -r '.payload' | base64 -d | jq '.predicate.packages | length'
```

**Provenance** (SLSA) records how an image was built: source repo, commit, builder, build arguments.
BuildKit generates it:

```bash
docker buildx build --provenance=mode=max --sbom=true -t youruser/myapp:1.0 --push .
docker buildx imagetools inspect youruser/myapp:1.0 --format '{{json .Provenance.SLSA}}' | jq '.invocation.configSource'
```

> `mode=max` includes build arguments in the provenance. Never pass secrets as build args (you shouldn't anyway).

## 11. GitHub Artifact Attestations

GitHub can sign build provenance for you using Sigstore, with no keys and nothing to install.
Verification uses the `gh` CLI.

In the workflow (needs `id-token: write` and `attestations: write`):

```yaml
      - name: Attest build provenance
        uses: actions/attest-build-provenance@v2
        with:
          subject-name: ghcr.io/${{ github.repository }}
          subject-digest: ${{ steps.build.outputs.digest }}
          push-to-registry: true
```

Verify anywhere:

```bash
gh attestation verify oci://ghcr.io/youruser/myapp:1.0 --owner youruser
```

## 12. Verify Before You Deploy

Signing is pointless if nobody checks. Verify at the last step before running.

### On a Docker host

[security/verify-and-pull.sh](../security/verify-and-pull.sh) verifies the signature, then pulls
**the exact digest that was verified** (so the tag can't change between check and pull):

```bash
# Key pair
./security/verify-and-pull.sh ghcr.io/youruser/myapp:1.0 --key cosign.pub

# Keyless (signed by your GitHub Actions workflow)
./security/verify-and-pull.sh ghcr.io/youruser/myapp:1.0 \
  --certificate-identity-regexp '^https://github.com/youruser/myapp/.github/workflows/' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com

# ✔ signature valid      → pulls ghcr.io/youruser/myapp@sha256:... and prints that reference
# ✘ no valid signature   → exits 1, nothing pulled
```

Everything after the image name is passed to `cosign verify`, so any verification option works.

Use the printed digest in your Compose file or `docker run`, not the tag.

### In Kubernetes

Use an admission controller that rejects unsigned images automatically:

- [Sigstore policy-controller](https://docs.sigstore.dev/policy-controller/overview/)
- [Kyverno](https://kyverno.io/) `verifyImages` rules
- [Ratify](https://ratify.dev/) with OPA Gatekeeper

## 13. A Complete CI Pipeline

Build → scan → push → SBOM and provenance → keyless sign → attest. Example file:
[security/ci/build-scan-sign.yml](../security/ci/build-scan-sign.yml)
(copy it to `.github/workflows/` in your app repository).

```yaml
permissions:
  contents: read
  packages: write
  id-token: write        # keyless signing
  attestations: write    # GitHub attestations
  security-events: write # upload scan results to the Security tab

steps:
  # ... checkout, buildx, login ...
  - name: Build for scanning
    uses: docker/build-push-action@v6
    with: { load: true, tags: "scan:ci" }

  - name: Scan (fail on fixable HIGH/CRITICAL)
    run: trivy image --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 scan:ci

  - name: Build and push with SBOM and provenance
    id: build
    uses: docker/build-push-action@v6
    with: { push: true, sbom: true, provenance: mode=max, tags: "..." }

  - uses: sigstore/cosign-installer@v3
  - name: Sign by digest (keyless)
    run: cosign sign --yes ghcr.io/${{ github.repository }}@${{ steps.build.outputs.digest }}
```

## 14. Other Tools: Notation, Docker Content Trust

| Tool | Status | Notes |
|------|--------|-------|
| **cosign / Sigstore** | Most widely used | Keyless or keys; used by Kubernetes, npm, PyPI, Homebrew |
| **Notation** (Notary Project v2, CNCF) | Active | X.509 certificate based; strong in Azure (ACR) and AWS (Signer). `notation sign`, `notation verify` |
| **Docker Content Trust** (`DOCKER_CONTENT_TRUST=1`, Notary v1) | Legacy, being retired | Don't start new work with it. Use cosign or Notation |

## 15. Cheatsheet

```bash
# --- Scan ---
trivy image --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 IMAGE
trivy image --scanners secret IMAGE
trivy fs --scanners vuln,secret .
trivy config .
grype IMAGE --fail-on high --only-fixed
docker scout cves --only-severity critical,high IMAGE
docker scout recommendations IMAGE

# --- SBOM ---
docker buildx build --sbom=true --provenance=mode=max -t IMAGE --push .
syft IMAGE -o spdx-json=sbom.spdx.json
grype sbom:./sbom.spdx.json

# --- Sign (key pair) ---
cosign generate-key-pair
cosign sign --key cosign.key IMAGE@sha256:DIGEST
cosign verify --key cosign.pub IMAGE@sha256:DIGEST

# --- Sign (keyless) ---
cosign sign IMAGE@sha256:DIGEST
cosign verify IMAGE@sha256:DIGEST --certificate-identity ID --certificate-oidc-issuer ISSUER

# --- Attest ---
cosign attest --key cosign.key --type spdxjson --predicate sbom.spdx.json IMAGE@sha256:DIGEST
cosign verify-attestation --key cosign.pub --type spdxjson IMAGE@sha256:DIGEST
cosign tree IMAGE@sha256:DIGEST
gh attestation verify oci://IMAGE:TAG --owner OWNER
```

---

Previous: [Docker Security](14-docker-security.md) | Back to [README](../README.md)
