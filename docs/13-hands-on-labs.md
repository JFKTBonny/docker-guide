# 13. Hands-On Labs

Reading builds knowledge; doing builds skill. Each lab has a goal, steps, a way to check
your result, and hints. Do them in order: each one uses skills from the previous ones.

Work in a scratch folder, for example `mkdir -p ~/docker-labs && cd ~/docker-labs`.

| # | Lab | Skills | Chapters |
|---|-----|--------|----------|
| 1 | [Serve your own web page](#lab-1-serve-your-own-web-page) | run, ports, bind mounts | 2, 3 |
| 2 | [Your first Dockerfile](#lab-2-your-first-dockerfile) | build, CMD, layers | 2, 6 |
| 3 | [Shrink an image by 95%](#lab-3-shrink-an-image-by-95) | multi-stage, distroless | 6 |
| 4 | [Data that survives](#lab-4-data-that-survives) | volumes, backups | 3 |
| 5 | [Two containers talking](#lab-5-two-containers-talking) | networks, DNS | 3 |
| 6 | [A full stack with Compose](#lab-6-a-full-stack-with-compose) | Compose, healthchecks | 4, 9 |
| 7 | [Fix the broken image](#lab-7-fix-the-broken-image) | debugging | 5, 10 |
| 8 | [Lock it down](#lab-8-lock-it-down) | hardening | 8 |
| 9 | [Build for every CPU](#lab-9-build-for-every-cpu) | buildx, multi-platform | 7 |
| 10 | [Ship it with CI](#lab-10-ship-it-with-ci) | registries, GitHub Actions | 11 |
| 11 | [Scan, triage, fix](#lab-11-scan-triage-fix) | vulnerability scanning | 15 |
| 12 | [Sign and verify](#lab-12-sign-and-verify) | cosign, SBOM, attestations | 15 |
| 13 | [Audit and attack yourself](#lab-13-audit-and-attack-yourself) | container escape risks, audit | 14 |

---

## Lab 1: Serve Your Own Web Page

**Goal:** nginx serves an HTML file from your machine, and edits show up without restarting.

1. Create `site/index.html` with any content.
2. Run nginx with `site/` bind-mounted read-only to `/usr/share/nginx/html`, published on port 8080.
3. Open http://localhost:8080, edit the file, refresh.

**Check:** `curl -s localhost:8080` prints your HTML.

**Stretch:** run a second copy on port 8081 at the same time. Why does this work, but two copies on the same host port don't?

<details><summary>Hint</summary>

```bash
docker run -d --name lab1 -p 8080:80 -v "$(pwd)/site:/usr/share/nginx/html:ro" nginx:alpine
```
</details>

## Lab 2: Your First Dockerfile

**Goal:** package a tiny Python web server as an image.

`app.py`:

```python
from http.server import BaseHTTPRequestHandler, HTTPServer
import os, socket

class H(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.end_headers()
        self.wfile.write(f"Hello from {socket.gethostname()} v{os.getenv('APP_VERSION', '0')}\n".encode())

HTTPServer(("0.0.0.0", 8000), H).serve_forever()
```

1. Write a Dockerfile based on `python:3.12-slim` that runs `app.py` as a non-root user.
2. Build it as `lab2:1.0`, run it on port 8000.
3. Pass `APP_VERSION=2` at runtime and see the output change.
4. Run `docker stop` and time it. Is it instant or does it take 10 seconds? Why? ([Chapter 12](12-internals-and-gotchas.md#shell-form-breaks-signals))

**Check:** `curl localhost:8000` prints `Hello from <container-id> v2`.

**Stretch:** change only `app.py` and rebuild. Which steps were `CACHED`?

## Lab 3: Shrink an Image by 95%

**Goal:** take a Go app from a ~800 MB image to under 20 MB.

```bash
mkdir lab3 && cd lab3
go mod init lab3 2>/dev/null || docker run --rm -v "$PWD:/src" -w /src golang:1.26-alpine go mod init lab3
```

`main.go`:

```go
package main

import (
	"fmt"
	"net/http"
)

func main() {
	http.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) { fmt.Fprintln(w, "tiny!") })
	http.ListenAndServe(":8080", nil)
}
```

1. Write a single-stage Dockerfile `FROM golang:1.26` that builds and runs it. Note the size with `docker images`.
2. Rewrite it as a multi-stage build: compile in `golang:1.26-alpine` with `CGO_ENABLED=0`, copy the binary into `gcr.io/distroless/static-debian12:nonroot`.
3. Compare sizes.

**Check:** final image is under 20 MB and `curl localhost:8080` prints `tiny!`.

**Stretch:** try `FROM scratch` as the final stage. What do you lose? (Hint: CA certificates, a non-root user, `/tmp`.)

## Lab 4: Data That Survives

**Goal:** prove volumes persist, then back one up and restore it.

1. Run `postgres:16-alpine` with a named volume `labdata` on `/var/lib/postgresql/data`.
2. Create a table and insert a row with `docker exec -it ... psql -U postgres`.
3. `docker rm -f` the container. Start a new one with the same volume. Is the row still there?
4. Back up the volume to a tar file, delete the volume, restore it into a new volume, and check the row again.

**Check:** the row survives both the container removal and the backup/restore.

<details><summary>Hint: backup and restore a volume</summary>

```bash
# Backup
docker run --rm -v labdata:/data -v "$PWD:/backup" alpine tar czf /backup/labdata.tgz -C /data .
# Restore
docker volume create labdata2
docker run --rm -v labdata2:/data -v "$PWD:/backup" alpine tar xzf /backup/labdata.tgz -C /data
```

For databases in production, prefer the database's own dump tool (`pg_dump`), which is consistent while running.
</details>

## Lab 5: Two Containers Talking

**Goal:** understand Docker DNS and why the default bridge network is different.

1. Run two `alpine sleep 3600` containers `a` and `b` on the **default** network. From `a`, `ping b`. What happens?
2. Create a network `labnet`, run `c` and `d` on it. From `c`, `ping d`. What happens now?
3. Connect `a` to `labnet` with `docker network connect`. Can `a` reach `c` now?

**Check:** you can explain why name resolution works only on user-defined networks.

## Lab 6: A Full Stack with Compose

**Goal:** app + PostgreSQL + Redis + Adminer, started with one command.

1. Start from [compose/app-postgres-redis](../compose/app-postgres-redis).
2. Make the app wait until the database is healthy.
3. Put Adminer behind a `tools` profile so it starts only when asked.
4. Keep credentials in `.env`, and verify with `docker compose config` that they are filled in.

**Check:** `docker compose up -d --wait` returns successfully, and `docker compose --profile tools up -d` adds Adminer on http://localhost:8081.

## Lab 7: Fix the Broken Image

**Goal:** practice the debugging routine from [Chapter 10](10-debugging-and-inspection.md#1-a-debugging-routine).
This Dockerfile has **five** bugs. Build it, run it, and fix them one by one using only the error messages and Docker tools.

`server.js`:

```js
require("http").createServer((req, res) => res.end("fixed!\n")).listen(3000, "127.0.0.1");
```

`Dockerfile`:

```dockerfile
FROM node:24-alpine AS build
WORKDIR /app
COPY server.js .

FROM node:24-alpine
WORKDIR /srv
COPY --from=build /app/server.js /app/
USER node
EXPOSE 3000
CMD node /srv/server.js
```

Run it with: `docker run -d --name lab7 -p 3000:3000 lab7`.

**Check:** `curl localhost:3000` prints `fixed!` and `docker stop lab7` returns in under 2 seconds.

<details><summary>The five bugs</summary>

1. File copied to `/app/`, but `CMD` looks in `/srv/` (exit code 1, "Cannot find module")
2. App listens on `127.0.0.1`, unreachable through `-p` (should be `0.0.0.0`)
3. `CMD` in shell form: signals are not forwarded, `docker stop` takes 10 seconds
4. Node as PID 1 doesn't handle `SIGTERM` on its own: add `--init` or handle the signal in code
5. The build stage does nothing useful: one stage is enough here
</details>

## Lab 8: Lock It Down

**Goal:** run the Lab 2 image with every hardening flag from [Chapter 8](08-security-hardening.md#1-the-hardened-docker-run), and confirm it still works.

1. Add `--read-only`, `--cap-drop ALL`, `--security-opt no-new-privileges`, memory/CPU/PID limits.
2. If anything breaks, find what it needs (`docker diff`, `docker logs`) and allow only that.
3. Scan the image with Trivy or Docker Scout. Rebuild on a newer base image and compare.

**Check:** `docker exec <c> touch /test` fails with "Read-only file system", and the app still answers.

## Lab 9: Build for Every CPU

**Goal:** publish one tag that runs on both amd64 and arm64.

1. Create a `docker-container` buildx builder.
2. Build the Lab 3 image for `linux/amd64,linux/arm64` and push it to Docker Hub or a local registry (`registry:2` on port 5000).
3. Switch the Dockerfile to cross-compile with `--platform=$BUILDPLATFORM` and `TARGETARCH`. Compare build times.

**Check:** `docker buildx imagetools inspect <image>` lists both platforms.

## Lab 10: Ship It with CI

**Goal:** every push to `main` builds, scans and publishes your image.

1. Put the Lab 3 app in a GitHub repository.
2. Add the workflow from [Chapter 11](11-registries-and-ci-cd.md#5-github-actions-build-scan-push).
3. Push, then pull the image from `ghcr.io` on another machine (or after `docker image rm`).
4. Tag a release `v1.0.0` and check that `1.0.0` and `1.0` tags appear.

**Check:** `docker pull ghcr.io/<you>/<repo>:1.0.0` works.

## Lab 11: Scan, Triage, Fix

**Goal:** cut an image's HIGH/CRITICAL vulnerabilities to zero.

1. Scan an old image: `trivy image --severity HIGH,CRITICAL python:3.9`. Count the findings.
2. Scan `python:3.12-slim`, then `gcr.io/distroless/python3-debian12`. Compare the counts.
3. Scan the same image with Grype. Do the two scanners agree? Why not?
4. Build your Lab 2 image on the smallest base that still works. Add `--ignore-unfixed --exit-code 1`
   and make it pass.
5. Write a `.trivyignore` entry with a reason and an expiry date for one finding you accept.

**Check:** `trivy image --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 lab2:secure; echo $?` prints `0`.

## Lab 12: Sign and Verify

**Goal:** sign an image, attach a signed SBOM, and prove tampering is detected. Uses a local
registry and keeps signatures out of the public transparency log.

```bash
docker run -d --name reg -p 127.0.0.1:5000:5000 registry:2
docker tag lab2:1.0 localhost:5000/lab2:1.0 && docker push localhost:5000/lab2:1.0
DIGEST=$(docker buildx imagetools inspect localhost:5000/lab2:1.0 --format '{{.Manifest.Digest}}')
IMG=localhost:5000/lab2@$DIGEST
```

1. `cosign generate-key-pair`
2. Sign: `cosign sign --key cosign.key --tlog-upload=false $IMG`
3. Verify: `cosign verify --key cosign.pub --insecure-ignore-tlog=true $IMG`
4. Generate an SBOM with Syft and attach it: `cosign attest --key cosign.key --tlog-upload=false --type spdxjson --predicate sbom.spdx.json $IMG`
5. **Tamper:** rebuild lab2 with a small change, push it under the same tag `1.0`. Run
   `./security/verify-and-pull.sh localhost:5000/lab2:1.0 --key cosign.pub --insecure-ignore-tlog=true`. What happens, and why?
6. Generate a second key pair and verify with the wrong public key.

**Check:** step 3 succeeds; steps 5 and 6 fail with "no signatures found" / "no matching signatures".

<details><summary>Tip</summary>

No cosign installed? Use the container:
`alias cosign='docker run --rm --network host -u $(id -u) -e HOME=/tmp -v "$PWD:/w" -w /w ghcr.io/sigstore/cosign/cosign:latest'`.
Syft running against a plain-HTTP local registry needs `-e SYFT_REGISTRY_INSECURE_USE_HTTP=true`.
</details>

## Lab 13: Audit and Attack Yourself

**Goal:** see *why* the dangerous flags are dangerous, on a throwaway VM, never on a machine you care about.

1. Run `docker run -d --name bad -v /var/run/docker.sock:/var/run/docker.sock docker:cli sleep 3600`.
2. From inside it, start a container that mounts the host's root filesystem:
   `docker exec bad docker run --rm -v /:/host alpine cat /host/etc/shadow`. You just read a root-only host file.
3. Run `./security/audit-containers.sh`. Which findings does `bad` get?
4. Recreate the Lab 2 container with every hardening flag and audit again until it shows **no findings**.
5. Start Falco ([Chapter 14](14-docker-security.md#8-runtime-detection)) and `docker exec` into a container. Did it alert?

**Check:** the audit script exits `0` for your hardened container, and you can explain in one sentence why the socket mount equals root.

---

## Skills Self-Check

Tick these off as you become confident.

### Beginner

- [ ] Explain image vs container vs volume vs network
- [ ] Run, stop, remove containers; read logs; open a shell inside
- [ ] Publish ports and mount host folders
- [ ] Write a simple Dockerfile and build it
- [ ] Start a stack with `docker compose up -d` and tear it down

### Intermediate

- [ ] Write multi-stage Dockerfiles with good layer caching
- [ ] Use `.dockerignore`, non-root users, healthchecks, exec-form `CMD`
- [ ] Debug a crashing container using exit codes, logs and `--entrypoint sh`
- [ ] Use Compose overrides, profiles, healthcheck-based `depends_on` and Watch
- [ ] Push to and pull from a registry with sensible tags
- [ ] Clean up disk usage safely

### Advanced

- [ ] Build multi-platform images and cross-compile
- [ ] Use BuildKit secrets, SSH and cache mounts; export cache in CI
- [ ] Harden containers (capabilities, read-only, limits) and explain the firewall bypass
- [ ] Scan images, generate SBOMs, sign images
- [ ] Debug distroless containers via shared namespaces
- [ ] Explain namespaces, cgroups and layers, and how they cause the common gotchas
- [ ] Triage scanner findings: fix, upgrade base, or ignore with a reason and expiry
- [ ] Sign images (key pair and keyless), attach SBOMs, and verify before deploy
- [ ] Respond to a compromised container without destroying the evidence

## Interview-Style Questions

Try to answer each in two or three sentences. The chapter in brackets has the answer.

1. What is the difference between `CMD` and `ENTRYPOINT`? [12]
2. Why does `docker stop` sometimes take exactly 10 seconds? [12]
3. How do you keep a secret out of an image when the build needs it? [6, 7]
4. What happens to data written inside a container when it is removed? [3, 12]
5. Why might a container work on your Mac and fail with `exec format error` on a server? [12]
6. Why is a published database port reachable even though UFW blocks it? [8]
7. What does `depends_on` guarantee, and what doesn't it? [9]
8. How do multi-stage builds reduce image size and attack surface? [6]
9. A container exits with code 137. What do you check? [10]
10. What is the difference between `docker save` and `docker export`? [11]
11. How would you debug a distroless container that has no shell? [10]
12. Why does the order of instructions in a Dockerfile matter? [6]
13. Why is mounting `/var/run/docker.sock` into a container equivalent to giving it root on the host? [14]
14. Why should you sign and deploy by digest rather than by tag? [15]
15. What does keyless signing prove, and why must you pin `--certificate-identity` when verifying? [15]
16. Two scanners report different CVEs for the same image. Why, and what do you do? [15]
17. What is an SBOM, and how does it help when a new critical CVE is announced? [15]
18. A container is behaving suspiciously. What are your first three commands? [14]

---

Previous: [How Docker Works and Gotchas](12-internals-and-gotchas.md) | Next: [Docker Security](14-docker-security.md)
