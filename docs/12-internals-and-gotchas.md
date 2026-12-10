# 12. How Docker Works, and the Gotchas That Follow From It

Knowing what a container *is* explains most surprising behavior.

## Contents

1. [A container is just a process](#1-a-container-is-just-a-process)
2. [Images are stacked layers](#2-images-are-stacked-layers)
3. [The pieces: CLI, daemon, containerd, runc](#3-the-pieces-cli-daemon-containerd-runc)
4. [Containers vs virtual machines](#4-containers-vs-virtual-machines)
5. [Gotchas](#5-gotchas)
6. [Daemon settings worth changing](#6-daemon-settings-worth-changing)

## 1. A Container Is Just a Process

A container is a normal Linux process with three restrictions applied by the kernel:

| Kernel feature | What it does | Shows up as |
|----------------|--------------|-------------|
| **Namespaces** | Limit what the process can *see* | Its own PIDs (`pid`), network stack (`net`), filesystem mounts (`mnt`), hostname (`uts`), IPC, users (`user`) |
| **cgroups** | Limit what it can *use* | `--memory`, `--cpus`, `--pids-limit` |
| **Capabilities, seccomp, AppArmor/SELinux** | Limit what it can *do* | `--cap-drop`, `--security-opt` |

Prove it:

```bash
docker run -d --name sleeper alpine sleep 1000
ps aux | grep "sleep 1000"     # visible on the host as an ordinary process
docker exec sleeper ps         # inside, it is PID 1 and alone
docker rm -f sleeper
```

Consequences:

- Containers share the **host kernel**. A Linux container can't run on a Windows kernel directly.
  Docker Desktop on macOS/Windows runs a small Linux VM to provide one.
- A container lives as long as its **PID 1**. When that process exits, the container stops.

## 2. Images Are Stacked Layers

- Each filesystem-changing Dockerfile instruction (`RUN`, `COPY`, `ADD`) creates a read-only **layer**.
- Layers are stored once and shared between images (content-addressed by SHA-256).
- A running container adds a thin **writable layer** on top (copy-on-write, `overlay2` driver).
  Deleting the container deletes that layer, which is why you need volumes.
- Deleting a file in a later layer only *hides* it. The bytes stay in the earlier layer.

```bash
docker image inspect -f '{{json .RootFS.Layers}}' nginx:alpine | jq
docker system df -v      # shared vs unique size per image
```

## 3. The Pieces: CLI, Daemon, containerd, runc

```
docker CLI  --REST API-->  dockerd  -->  containerd  -->  runc  -->  your process
(client)                   (daemon)      (lifecycle)      (creates namespaces/cgroups, then exits)
```

- Images follow the **OCI** standard, so they also run on Podman, containerd, CRI-O and Kubernetes.
- The CLI can talk to a remote daemon: `DOCKER_HOST=ssh://user@host` or `docker context`.
- **Podman** is a daemonless, rootless-by-default alternative with a near-identical CLI (`alias docker=podman` mostly works).

## 4. Containers vs Virtual Machines

| | Container | Virtual machine |
|-|-----------|-----------------|
| Isolates | Processes, sharing the host kernel | Whole OS with its own kernel |
| Startup | Milliseconds | Seconds to minutes |
| Size | MBs | GBs |
| Security boundary | Weaker (kernel shared) | Stronger |
| Typical use | Packaging and running apps | Running different OSes, strong multi-tenant isolation |

For VM-level isolation with container ergonomics, look at gVisor (`--runtime=runsc`) or Kata Containers.

## 5. Gotchas

### `localhost` inside a container is the container itself

To reach another container, use its service or container name. To reach the host:

```bash
# Docker Desktop: built in. Linux: add it yourself
docker run --add-host=host.docker.internal:host-gateway myapp
```

### The app must listen on `0.0.0.0`

A server bound to `127.0.0.1` inside the container can't be reached through `-p`.
Frameworks that default to localhost: Flask (`--host=0.0.0.0`), Vite (`--host`), Next.js dev (`-H 0.0.0.0`), Rails (`-b 0.0.0.0`).

### `EXPOSE` doesn't publish anything

It is documentation. Only `-p` (or `ports:` in Compose) opens a port on the host.

### `CMD` vs `ENTRYPOINT`

| | No `ENTRYPOINT` | `ENTRYPOINT ["app"]` |
|-|-----------------|----------------------|
| No `CMD` | Error | `app` |
| `CMD ["--flag"]` | `--flag` (runs as the command) | `app --flag` |
| `docker run img x y` | `x y` | `app x y` |

`docker run --entrypoint sh img` replaces the entrypoint.

### Shell form breaks signals

`CMD npm start` runs `/bin/sh -c "npm start"`. The shell is PID 1 and doesn't forward `SIGTERM`, so
`docker stop` waits 10 seconds and then kills it. Use exec form `CMD ["node", "server.js"]`.
`npm start` also doesn't forward signals well: call `node` directly.

In an entrypoint script, end with `exec "$@"` so the app replaces the shell:

```sh
#!/bin/sh
set -e
./wait-for-db.sh
exec "$@"
```

### Entrypoint script fails with `no such file or directory`

The file exists, but it has Windows line endings (CRLF), so the kernel looks for `/bin/sh\r`.
Fix with `dos2unix entrypoint.sh`, and add `*.sh text eol=lf` to `.gitattributes`.

### `exec format error`

The image was built for another CPU architecture (e.g. built on an M1 Mac, run on an amd64 server).
Build with `--platform linux/amd64` or build multi-platform ([Chapter 7](07-buildkit-and-multi-platform.md)).

### Volumes vs bind mounts on first start

- An **empty named volume** is pre-filled with whatever the image has at that path.
- A **bind mount** always hides the image's content at that path.
- That's why bind-mounting your project over `/app` makes `node_modules` from the image disappear.

### Bind mount permission errors on Linux

Files in the container belong to UIDs, not names. If the container runs as UID 10001 and your
host files belong to UID 1000, writes fail. Options: run as your UID (`--user $(id -u):$(id -g)`),
`chown` the host folder to the container UID, or use a named volume.

### `ARG` scope

An `ARG` declared before `FROM` is only usable in `FROM` lines. Redeclare it (without a value) inside the stage:

```dockerfile
ARG VERSION=1.0
FROM alpine
ARG VERSION
RUN echo "$VERSION"
```

### Stale `apt-get update`

`RUN apt-get update` on its own line is cached forever, and a later `apt-get install` uses old
package lists. Always combine `update` and `install` in the same `RUN`.

### Alpine is not always better

Alpine uses musl instead of glibc. Python wheels may need compiling (slow builds), and
some native modules crash or behave differently. For Python, `-slim` (Debian) is usually the better choice.

### `latest` is not the latest

`latest` is just the tag used when you don't specify one. A machine that pulled `latest` last
month still has last month's image until it pulls again.

### Timezone and locale

Containers default to UTC. Set `-e TZ=Europe/Madrid` (the image needs `tzdata`) or, better, keep
servers in UTC and convert in the app.

### Docker published ports bypass UFW

See [Security Hardening](08-security-hardening.md#6-published-ports-and-the-firewall).

### Logs fill the disk

The default `json-file` log driver has no size limit. See the next section.

## 6. Daemon Settings Worth Changing

`/etc/docker/daemon.json` (restart Docker after editing: `sudo systemctl restart docker`):

```json
{
  "log-driver": "json-file",
  "log-opts": {
    "max-size": "10m",
    "max-file": "3"
  },
  "live-restore": true,
  "default-address-pools": [
    { "base": "172.30.0.0/16", "size": 24 }
  ]
}
```

| Setting | Why |
|---------|-----|
| `log-opts` | Rotates container logs so they can't fill the disk. Applies to newly created containers |
| `live-restore` | Containers keep running while the daemon restarts or upgrades |
| `default-address-pools` | Avoids clashes between Docker networks and your office/VPN subnets |

Validate the file before restarting:

```bash
sudo dockerd --validate --config-file /etc/docker/daemon.json
```

---

Previous: [Registries and CI/CD](11-registries-and-ci-cd.md) | Next: [Hands-On Labs](13-hands-on-labs.md)
