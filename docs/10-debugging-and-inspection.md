# 10. Debugging and Inspection

Quick fixes for common errors are in [Chapter 5](05-cleanup-and-troubleshooting.md).
This chapter is the toolbox for harder problems.

## Contents

1. [A debugging routine](#1-a-debugging-routine)
2. [Exit codes](#2-exit-codes)
3. [Logs](#3-logs)
4. [Inspect with `--format`](#4-inspect-with---format)
5. [Look inside a container](#5-look-inside-a-container)
6. [Debug images with no shell (distroless, scratch)](#6-debug-images-with-no-shell-distroless-scratch)
7. [Network debugging](#7-network-debugging)
8. [Debug a build](#8-debug-a-build)
9. [Explore image layers](#9-explore-image-layers)
10. [Events and the daemon](#10-events-and-the-daemon)

## 1. A Debugging Routine

When a container misbehaves, go through these in order:

```bash
docker ps -a                                   # 1. Is it running? What is the STATUS / exit code?
docker logs --tail 50 web                      # 2. What did it print?
docker inspect -f '{{.State.ExitCode}} OOM={{.State.OOMKilled}} Restarts={{.RestartCount}}' web   # 3. Why did it stop?
docker exec -it web sh                         # 4. If running, look around inside
docker run --rm -it --entrypoint sh myapp:1.0  # 5. If it crashes on start, start a shell instead of the app
```

## 2. Exit Codes

| Code | Meaning | Typical cause |
|------|---------|---------------|
| `0` | Exited normally | The main process finished. Containers stop when PID 1 exits. A server must stay in the foreground |
| `1` | Application error | Check the logs |
| `125` | `docker run` itself failed | Bad flag, name conflict, port in use |
| `126` | Command can't be executed | Missing execute permission (`chmod +x`), wrong architecture |
| `127` | Command not found | Typo in `CMD`, binary not in `PATH`, missing in the final stage of a multi-stage build |
| `137` | Killed (SIGKILL, 128+9) | Out of memory (check `OOMKilled`) or `docker kill`, or didn't stop within the 10s grace period |
| `139` | Segmentation fault (128+11) | Native crash, often a glibc/musl (Alpine) incompatibility |
| `143` | Terminated (SIGTERM, 128+15) | Normal response to `docker stop` |

## 3. Logs

```bash
docker logs -f web                    # follow
docker logs --tail 100 web            # last 100 lines
docker logs --since 15m web           # last 15 minutes
docker logs --since 2026-01-01T10:00:00 --until 2026-01-01T11:00:00 web
docker logs -t web                    # add timestamps
docker logs web 2>&1 | grep -i error  # logs go to stdout AND stderr: merge before grep

# Where the log file lives on the host (json-file driver)
docker inspect -f '{{.LogPath}}' web
```

Apps must log to **stdout/stderr**, not to files, or `docker logs` shows nothing.
Official images do this by linking files to the streams, for example:

```dockerfile
RUN ln -sf /dev/stdout /var/log/nginx/access.log \
    && ln -sf /dev/stderr /var/log/nginx/error.log
```

## 4. Inspect with `--format`

`docker inspect` returns a lot of JSON. Go templates pick out what you need.

```bash
# IP address(es)
docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}} {{end}}' web

# Environment variables
docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' web

# Mounts
docker inspect -f '{{json .Mounts}}' web | jq

# Port mappings
docker port web

# The exact command being run
docker inspect -f '{{json .Config.Entrypoint}} {{json .Config.Cmd}}' web

# Health check history (last results and their output)
docker inspect -f '{{json .State.Health}}' web | jq

# Image digest a container is running
docker inspect -f '{{.Image}}' web

# Which user, working dir and exposed ports an image uses
docker image inspect -f 'User={{.Config.User}} WorkDir={{.Config.WorkingDir}} Ports={{json .Config.ExposedPorts}}' myapp:1.0
```

Format the list commands too:

```bash
docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
docker images --format 'table {{.Repository}}:{{.Tag}}\t{{.Size}}' | sort -k2 -h
docker ps -q --filter status=exited           # IDs of stopped containers
docker ps --filter "label=com.docker.compose.project=myproj"
```

## 5. Look Inside a Container

```bash
docker exec -it web sh                 # shell
docker exec -it -u root web sh         # shell as root (to install debug tools temporarily)
docker exec web env                    # environment as the app sees it
docker top web                         # processes
docker stats --no-stream               # one-shot CPU/memory snapshot
docker diff web                        # files changed since start (A/C/D)
docker cp web:/app/config.json .       # copy a file out
docker cp ./fix.conf web:/etc/app/     # copy a file in

# Save the state of a broken container and explore it as an image
docker commit web web-debug
docker run --rm -it --entrypoint sh web-debug
```

## 6. Debug Images With No Shell (distroless, scratch)

Minimal images have no `sh`, so `docker exec` fails. Attach a tools container that shares
its namespaces instead:

```bash
# Share the network: test ports and DNS exactly as the app sees them
docker run --rm -it --network container:web nicolaka/netshoot

# Share the process list too: see the app's processes and files via /proc/1/root
docker run --rm -it --pid container:web --network container:web busybox sh
ls /proc/1/root/app
```

Docker Desktop also provides `docker debug web`, which opens a shell with tools inside any container.

From the Linux host, `nsenter` runs host tools inside a container's namespaces:

```bash
PID=$(docker inspect -f '{{.State.Pid}}' web)
sudo nsenter -t "$PID" -n ss -tlnp      # listening ports inside the container
```

## 7. Network Debugging

[`nicolaka/netshoot`](https://github.com/nicolaka/netshoot) contains curl, dig, nslookup, tcpdump, iperf, ss and more.

```bash
# Can I reach the db service from the app's network?
docker run --rm -it --network myproj_default nicolaka/netshoot
  dig db                     # does the name resolve? (Docker DNS is 127.0.0.11)
  nc -zv db 5432             # is the port open?
  curl -v http://api:8080/health

# Capture traffic of a container
docker run --rm -it --network container:web nicolaka/netshoot tcpdump -i eth0 port 80

# Which containers are on a network, with their IPs
docker network inspect -f '{{range .Containers}}{{.Name}} {{.IPv4Address}}{{println}}{{end}}' mynet
```

Checklist when "connection refused":

1. Is the app listening on `0.0.0.0`, not `127.0.0.1`? (`127.0.0.1` inside a container means *only that container*)
2. Are both containers on the same user-defined network?
3. Are you using the container port (`5432`), not the host-mapped port?
4. Is the target actually ready? (`depends_on` + healthcheck)

## 8. Debug a Build

```bash
# See full output of every step, no cache
docker build --progress=plain --no-cache -t myapp .

# Stop at a stage and look inside it
docker build --target build -t myapp:build .
docker run --rm -it myapp:build sh

# Check what ends up in the build context (is .dockerignore working?)
docker build -t ctx-check -f- . <<'EOF'
FROM busybox
COPY . /ctx
CMD ["find", "/ctx", "-maxdepth", "2"]
EOF
docker run --rm ctx-check
```

Add a temporary debugging step to a failing Dockerfile:

```dockerfile
RUN ls -la /app && cat /app/package.json && env
```

## 9. Explore Image Layers

```bash
docker history myapp:1.0                    # size of each layer and the instruction that made it
docker history --no-trunc myapp:1.0         # full commands

# dive: browse layers interactively, find wasted space
docker run --rm -it -v /var/run/docker.sock:/var/run/docker.sock wagoodman/dive myapp:1.0

# Export the filesystem and look at it on the host
docker create --name tmp myapp:1.0
docker export tmp | tar -tv | less
docker rm tmp
```

## 10. Events and the Daemon

```bash
# Live stream of what Docker is doing (start, die, oom, health_status...)
docker events
docker events --filter container=web --filter event=die
docker events --since 1h --filter type=container

# Daemon info and warnings
docker info

# Daemon logs (systemd)
journalctl -u docker.service --since "1 hour ago"

# Daemon config file
cat /etc/docker/daemon.json
```

---

Previous: [Advanced Compose](09-compose-advanced.md) | Next: [Registries and CI/CD](11-registries-and-ci-cd.md)
