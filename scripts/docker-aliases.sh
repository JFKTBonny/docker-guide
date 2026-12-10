#!/usr/bin/env bash
# Docker shell shortcuts. Load them in your shell by adding this line to ~/.bashrc or ~/.zshrc:
#
#   source /path/to/docker-guide/scripts/docker-aliases.sh
#
# Run `dhelp` to list everything defined here.

# Repository root, so functions can call the scripts in security/
_DOCKER_GUIDE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)"

# ---------- Aliases ----------
alias d='docker'
alias dc='docker compose'
alias dps='docker ps --format "table {{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}"'
alias dpsa='docker ps -a --format "table {{.Names}}\t{{.Image}}\t{{.Status}}"'
alias di='docker images --format "table {{.Repository}}:{{.Tag}}\t{{.ID}}\t{{.Size}}\t{{.CreatedSince}}"'
alias dlf='docker logs -f --tail 100'
alias ddf='docker system df'
alias dcu='docker compose up -d'
alias dcub='docker compose up -d --build'
alias dcd='docker compose down'
alias dcl='docker compose logs -f --tail 100'
alias dcps='docker compose ps'

# ---------- Functions ----------

# Open a shell in a running container, trying bash first, then sh.
# Usage: dsh <container> [user]
dsh() {
  [ -z "$1" ] && { echo "usage: dsh <container> [user]"; return 1; }
  local user_opt=()
  [ -n "$2" ] && user_opt=(-u "$2")
  docker exec -it "${user_opt[@]}" "$1" sh -c 'command -v bash >/dev/null && exec bash || exec sh'
}

# Start a throwaway shell in an image, ignoring its entrypoint.
# Usage: drun <image>
drun() {
  [ -z "$1" ] && { echo "usage: drun <image>"; return 1; }
  docker run --rm -it --entrypoint sh "$1"
}

# Show IP address(es) of a container.
# Usage: dip <container>
dip() {
  docker inspect -f '{{range $n, $c := .NetworkSettings.Networks}}{{$n}}: {{$c.IPAddress}}{{println}}{{end}}' "$1"
}

# Show why a container stopped: status, exit code, OOM, restarts.
# Usage: dwhy <container>
dwhy() {
  docker inspect -f 'Status={{.State.Status}} Exit={{.State.ExitCode}} OOMKilled={{.State.OOMKilled}} Restarts={{.RestartCount}} Error={{.State.Error}}' "$1"
  echo "--- last 20 log lines ---"
  docker logs --tail 20 "$1" 2>&1
}

# Show the health check status and the last results.
# Usage: dhealth <container>
dhealth() {
  if command -v jq >/dev/null; then
    docker inspect -f '{{json .State.Health}}' "$1" | jq
  else
    docker inspect -f '{{json .State.Health}}' "$1"
  fi
}

# Show environment variables of a container, sorted.
# Usage: denv <container>
denv() {
  docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$1" | sort
}

# Attach a network toolbox (curl, dig, tcpdump...) to a container's network.
# Works for distroless images that have no shell.
# Usage: dnet <container>
dnet() {
  docker run --rm -it --network "container:$1" nicolaka/netshoot
}

# Stop all running containers (asks first).
dstopall() {
  [ -z "$(docker ps -q)" ] && { echo "No running containers."; return 0; }
  docker ps --format '  {{.Names}} ({{.Image}})'
  printf 'Stop all of these? [y/N] '
  local ans
  read -r ans
  if [ "$ans" = "y" ]; then
    # shellcheck disable=SC2046  # one argument per container ID is intended
    docker stop $(docker ps -q)
  fi
}

# Safe cleanup: stopped containers, dangling images, unused networks and build cache.
# Never touches volumes.
dclean() {
  docker container prune -f
  docker image prune -f
  docker network prune -f
  docker builder prune -f
  docker system df
}

# Lint a Dockerfile with Hadolint (default: ./Dockerfile).
# Usage: dlint [path/to/Dockerfile]
dlint() {
  docker run --rm -i hadolint/hadolint < "${1:-Dockerfile}"
}

# Scan an image for HIGH and CRITICAL vulnerabilities with Trivy.
# Usage: dscan <image>
dscan() {
  docker run --rm -v /var/run/docker.sock:/var/run/docker.sock \
    aquasec/trivy image --severity HIGH,CRITICAL "$1"
}

# Audit running containers for risky security settings.
# Usage: daudit [container ...]
daudit() {
  "$_DOCKER_GUIDE_DIR/security/audit-containers.sh" "$@"
}

# Scan an image for leaked secrets (keys, tokens, passwords) in its layers.
# Usage: dsecrets <image>
dsecrets() {
  docker run --rm -v /var/run/docker.sock:/var/run/docker.sock \
    aquasec/trivy image --scanners secret "$1"
}

# List everything defined in this file.
dhelp() {
  cat <<'HELP'
Aliases:
  d, dc            docker, docker compose
  dps, dpsa        running / all containers (compact table)
  di               images with size and age
  dlf <c>          follow last 100 log lines
  ddf              disk usage
  dcu, dcub, dcd   compose up -d, up -d --build, down
  dcl, dcps        compose logs -f, compose ps
Functions:
  dsh <c> [user]   shell into a container (bash or sh)
  drun <image>     throwaway shell in an image
  dip <c>          container IP address(es)
  dwhy <c>         why did it stop? (exit code, OOM, last logs)
  dhealth <c>      health check results
  denv <c>         environment variables
  dnet <c>         network toolbox attached to a container
  dstopall         stop all running containers (asks first)
  dclean           safe cleanup (no volumes)
  dlint [file]     Hadolint a Dockerfile
  dscan <image>    Trivy vulnerability scan (HIGH, CRITICAL)
  dsecrets <image> Trivy scan for leaked secrets in image layers
  daudit [c...]    audit running containers for risky settings
HELP
}
