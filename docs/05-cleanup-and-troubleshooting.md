# 5. Cleanup and Troubleshooting

## Cleanup

```bash
# Remove stopped containers
docker container prune

# Remove unused images
docker image prune -a

# Remove unused volumes (deletes data!)
docker volume prune

# Remove unused networks
docker network prune

# Remove everything unused at once
docker system prune -a

# Check disk usage
docker system df

# Detailed usage per image, container and volume
docker system df -v

# Remove build cache (often the biggest item)
docker builder prune

# Remove only things older than 24 hours
docker system prune --filter "until=24h"
```

> `docker system prune` does **not** remove volumes unless you add `--volumes`.
> Run `docker system df` first and check what you are about to delete.

### Find what is eating disk space

```bash
# Biggest images
docker images --format '{{.Size}}\t{{.Repository}}:{{.Tag}}' | sort -h | tail

# Container log files (these grow forever by default)
sudo du -h /var/lib/docker/containers/*/*-json.log | sort -h | tail

# Empty one container's log without stopping it
sudo truncate -s 0 "$(docker inspect -f '{{.LogPath}}' CONTAINER_NAME)"
```

Prevent it permanently with log rotation in `/etc/docker/daemon.json`
(see [Daemon settings](12-internals-and-gotchas.md#6-daemon-settings-worth-changing)).

## Troubleshooting

### Container exits immediately

```bash
docker ps -a
docker logs CONTAINER_NAME
docker inspect -f '{{.State.ExitCode}}' CONTAINER_NAME
```

Look up the exit code in [Debugging and Inspection](10-debugging-and-inspection.md#2-exit-codes).
Exit code `0` right after start usually means the main process doesn't stay in the foreground
(e.g. a service that daemonizes, or a shell with nothing to do).

### `exec format error`

The image was built for another CPU architecture (e.g. on an Apple Silicon Mac, run on an amd64 server).

```bash
docker image inspect -f '{{.Architecture}}' myapp:1.0
docker build --platform linux/amd64 -t myapp:1.0 .
```

### `exec ./entrypoint.sh: no such file or directory` (but the file exists)

The script has Windows line endings, or its shebang points to a shell the image doesn't have
(`#!/bin/bash` on Alpine). Convert with `dos2unix`, or use `#!/bin/sh`.

### Container is restarting in a loop

```bash
docker inspect -f 'Restarts={{.RestartCount}} OOM={{.State.OOMKilled}} Exit={{.State.ExitCode}}' CONTAINER_NAME
docker logs --tail 50 CONTAINER_NAME
```

`OOM=true` means it ran out of memory: raise `--memory` or fix the leak.

### App works inside the container but not from the browser

The app is listening on `127.0.0.1` inside the container. Make it listen on `0.0.0.0`.
Check with:

```bash
docker exec CONTAINER_NAME netstat -tlnp   # or: ss -tlnp
```

### Port already in use

Find what is using the port (Linux/macOS):

```bash
sudo lsof -i :8080
```

Or map a different host port:

```bash
docker run -d -p 8081:80 nginx:latest
```

### Permission denied on Linux

Add your user to the docker group, then log out and back in:

```bash
sudo usermod -aG docker $USER
```

### Debug a failing image

Override its start command and look around:

```bash
docker run --rm -it --entrypoint sh myapp:1.0
```

### Build uses old code

```bash
docker build --no-cache -t myapp:1.0 .
```

### Container cannot reach another container

Make sure both are on the same user-defined network and use the container name as the hostname:

```bash
docker network inspect mynet
```

Containers on the **default** bridge network can't resolve each other by name. Create your own network.

### DNS or internet doesn't work inside containers

```bash
docker run --rm busybox nslookup google.com
```

Common causes are a VPN or corporate DNS. Set DNS servers in `/etc/docker/daemon.json`
(`"dns": ["1.1.1.1", "8.8.8.8"]`) and restart Docker.

### `pull access denied` or `manifest unknown`

The image name or tag is wrong, the image is private (`docker login` first), or the tag doesn't exist
for your platform. Check with `docker buildx imagetools inspect IMAGE:TAG`.

### `toomanyrequests` when pulling

You hit Docker Hub's pull rate limit. Run `docker login` (authenticated users get a higher limit)
or use a registry mirror.

### Permission denied writing to a bind mount

The container's user ID doesn't own the host folder. See
[Bind mount permission errors](12-internals-and-gotchas.md#bind-mount-permission-errors-on-linux).

### Changes to compose.yaml or .env are ignored

`docker compose restart` doesn't reload configuration. Run `docker compose up -d` (add `--build` if
the Dockerfile or code changed).

### Check container health

```bash
docker inspect --format='{{.State.Health.Status}}' CONTAINER_NAME
```

---

Previous: [Docker Compose](04-docker-compose.md) | Next: [Dockerfile Best Practices](06-dockerfile-best-practices.md)
