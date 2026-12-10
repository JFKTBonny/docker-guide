# 9. Advanced Compose

Builds on [Chapter 4](04-docker-compose.md).

## Contents

1. [Variables: `.env` vs `env_file`](#1-variables-env-vs-env_file)
2. [Override files: dev vs prod](#2-override-files-dev-vs-prod)
3. [Profiles: optional services](#3-profiles-optional-services)
4. [Compose Watch: live reload](#4-compose-watch-live-reload)
5. [Reuse config: anchors, `extends`, `include`](#5-reuse-config-anchors-extends-include)
6. [Startup order and healthchecks](#6-startup-order-and-healthchecks)
7. [Networks in Compose](#7-networks-in-compose)
8. [Scaling and resources](#8-scaling-and-resources)
9. [Handy commands](#9-handy-commands)
10. [Common mistakes](#10-common-mistakes)

## 1. Variables: `.env` vs `env_file`

These are **two different things**, and mixing them up is the most common Compose confusion.

| | `.env` file (project folder) | `env_file:` key |
|-|------------------------------|-----------------|
| Used by | Compose itself, to fill in `${VAR}` in `compose.yaml` | The container, as environment variables |
| Loaded | Automatically | Only when listed under a service |

Interpolation syntax:

```yaml
services:
  app:
    image: "myapp:${TAG:-latest}"        # default if TAG is unset or empty
    environment:
      DB_HOST: ${DB_HOST:?DB_HOST is required}   # fail with a message if unset
      LOG_LEVEL: ${LOG_LEVEL-info}       # default only if unset
      PRICE: "$$5"                       # literal $ (escape with $$)
```

Precedence for container variables (highest first):

1. `docker compose run -e VAR=x`
2. `environment:` in the Compose file
3. `env_file:`
4. `ENV` in the Dockerfile

See exactly what Compose will run, with all variables filled in:

```bash
docker compose config
```

Use a different variables file:

```bash
docker compose --env-file .env.staging up -d
```

## 2. Override Files: Dev vs Prod

Compose automatically merges `compose.yaml` + `compose.override.yaml`.
Put production settings in the base file and dev-only tweaks in the override.

`compose.yaml` (base, production-like):

```yaml
services:
  app:
    image: youruser/myapp:${TAG:-latest}
    restart: unless-stopped
```

`compose.override.yaml` (used automatically in development):

```yaml
services:
  app:
    build: .
    volumes:
      - ./src:/app/src
    environment:
      LOG_LEVEL: debug
    ports:
      - "9229:9229"   # debugger
```

```bash
# Development: base + override
docker compose up -d

# Production: base + prod file only (override is ignored when -f is given)
docker compose -f compose.yaml -f compose.prod.yaml up -d

# Check the merged result
docker compose -f compose.yaml -f compose.prod.yaml config
```

## 3. Profiles: Optional Services

Services with a profile start only when that profile is enabled.

```yaml
services:
  app:
    build: .
  db:
    image: postgres:16-alpine

  adminer:
    image: adminer
    ports: ["8081:8080"]
    profiles: [tools]

  migrate:
    build: .
    command: ["npm", "run", "migrate"]
    profiles: [setup]
```

```bash
docker compose up -d                        # app + db only
docker compose --profile tools up -d        # also adminer
COMPOSE_PROFILES=tools,setup docker compose up -d
docker compose run --rm migrate             # running a service directly enables its profile
```

## 4. Compose Watch: Live Reload

Syncs code into running containers when files change, without bind mounts.
Works the same on Linux, macOS and Windows (no file-permission or performance issues).

```yaml
services:
  web:
    build: .
    command: ["npm", "run", "dev"]
    develop:
      watch:
        # Copy changed source files into the container (dev server hot-reloads)
        - action: sync
          path: ./src
          target: /app/src
          ignore:
            - node_modules/
        # Copy and restart the container (config the app reads only at start)
        - action: sync+restart
          path: ./config
          target: /app/config
        # Rebuild the image when dependencies change
        - action: rebuild
          path: package.json
```

```bash
docker compose watch
# or start and watch in one step
docker compose up --watch
```

Full example: [compose/dev-watch](../compose/dev-watch).

## 5. Reuse Config: Anchors, `extends`, `include`

### YAML anchors with `x-` extension fields

Top-level keys that start with `x-` are ignored by Compose, so they are a place for shared snippets.

```yaml
x-common: &common
  restart: unless-stopped
  init: true
  logging:
    driver: json-file
    options:
      max-size: "10m"
      max-file: "3"

x-app-env: &app-env
  DATABASE_URL: postgres://postgres:secret@db:5432/app
  REDIS_URL: redis://redis:6379

services:
  api:
    <<: *common
    build: .
    environment:
      <<: *app-env
      ROLE: api
  worker:
    <<: *common
    build: .
    command: ["node", "worker.js"]
    environment:
      <<: *app-env
      ROLE: worker
```

### `extends`: inherit from another service (or file)

```yaml
services:
  worker:
    extends:
      file: common.yaml
      service: base-node
    command: ["node", "worker.js"]
```

### `include`: split a large stack into files

```yaml
include:
  - ./infra/databases.yaml
  - ./infra/monitoring.yaml

services:
  app:
    build: .
```

## 6. Startup Order and Healthchecks

`depends_on` without a condition only waits for the container to **start**, not to be **ready**.

```yaml
services:
  app:
    build: .
    depends_on:
      db:
        condition: service_healthy
        restart: true                 # restart app if db is restarted
      migrate:
        condition: service_completed_successfully

  migrate:
    build: .
    command: ["npm", "run", "migrate"]
    depends_on:
      db:
        condition: service_healthy
```

Healthchecks for common services:

```yaml
# PostgreSQL
test: ["CMD-SHELL", "pg_isready -U $${POSTGRES_USER} -d $${POSTGRES_DB}"]
# MySQL / MariaDB
test: ["CMD", "mysqladmin", "ping", "-h", "localhost"]
# Redis
test: ["CMD", "redis-cli", "ping"]
# MongoDB
test: ["CMD", "mongosh", "--quiet", "--eval", "db.adminCommand('ping')"]
# RabbitMQ
test: ["CMD", "rabbitmq-diagnostics", "-q", "ping"]
# Elasticsearch / OpenSearch
test: ["CMD-SHELL", "curl -fs http://localhost:9200/_cluster/health || exit 1"]
# HTTP app on an Alpine image
test: ["CMD", "wget", "-qO-", "http://localhost:3000/health"]
```

Wait until everything is healthy (useful in CI):

```bash
docker compose up -d --wait
```

## 7. Networks in Compose

Split front-end and back-end traffic so the proxy cannot talk to the database directly:

```yaml
services:
  proxy:
    image: nginx:alpine
    ports: ["80:80"]
    networks: [frontend]
  api:
    build: .
    networks: [frontend, backend]
  db:
    image: postgres:16-alpine
    networks: [backend]

networks:
  frontend:
  backend:
    internal: true     # no internet access from this network
```

Reach a service on the host machine from a container:

```yaml
services:
  app:
    extra_hosts:
      - "host.docker.internal:host-gateway"   # needed on Linux; built in on Docker Desktop
```

## 8. Scaling and Resources

```bash
# Run 3 copies of the worker (don't publish fixed host ports on scaled services)
docker compose up -d --scale worker=3
```

```yaml
services:
  worker:
    build: .
    deploy:
      replicas: 3
      resources:
        limits:
          cpus: "0.5"
          memory: 256M
```

## 9. Handy Commands

```bash
docker compose ps -a                     # include stopped containers
docker compose logs -f --tail 100 app    # last 100 lines, then follow
docker compose logs --since 10m          # last 10 minutes
docker compose top                       # processes in each container
docker compose images                    # images used by the project
docker compose pull                      # pull newer images
docker compose up -d --no-deps app       # recreate only app, not its dependencies
docker compose up -d --force-recreate    # recreate even if nothing changed
docker compose cp app:/app/log.txt .     # copy files out of a service
docker compose exec -u root app sh       # shell as root (for debugging)
docker compose -p myproj up -d           # set the project name explicitly
docker compose ls                        # list all running Compose projects
docker compose down --rmi local          # also remove images built by this project
```

Set the project name in the file instead of with `-p`:

```yaml
name: myproject
services:
  ...
```

## 10. Common Mistakes

| Mistake | Fix |
|---------|-----|
| `version: "3.8"` at the top | Obsolete and ignored. Delete it |
| App uses `localhost` to reach the database | Use the service name: `db:5432` |
| Expecting `depends_on` to wait for readiness | Add `condition: service_healthy` and a healthcheck |
| `docker compose down -v` in production | `-v` deletes named volumes, including your data |
| Bind-mounting the project over `/app` hides `node_modules` from the image | Add an anonymous volume: `- /app/node_modules`, or use Compose Watch |
| Changing `.env` and running `restart` | `restart` doesn't re-read config. Run `docker compose up -d` |
| Editing the Dockerfile and running `up -d` | Add `--build`, or Compose keeps the old image |
| Using `docker-compose` (v1, with a hyphen) | v1 is no longer maintained. Use `docker compose` |

---

Previous: [Security Hardening](08-security-hardening.md) | Next: [Debugging and Inspection](10-debugging-and-inspection.md)
