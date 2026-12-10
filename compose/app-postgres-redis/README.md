# Compose: App + PostgreSQL + Redis (+ Adminer)

A more complete stack that shows the techniques from
[Advanced Compose](../../docs/09-compose-advanced.md):

- YAML anchors (`x-defaults`) for shared restart and log-rotation settings
- `depends_on` with `service_healthy`, and `restart: true` so the app restarts with the database
- Separate `frontend` and `backend` networks: the database and Redis publish no ports
- A `tools` profile: Adminer starts only when asked, and only on `127.0.0.1`
- Persistent volumes for PostgreSQL and Redis (append-only file enabled)
- Memory limit and `no-new-privileges` on the app

## Usage

Copy `compose.yaml` and `.env.example` into your project root (next to your `Dockerfile`), then:

```bash
cp .env.example .env          # set a real password
docker compose up -d --build --wait
```

Inside the app:

| Variable | Value |
|----------|-------|
| `DATABASE_URL` | `postgres://USER:PASSWORD@db:5432/DB` |
| `REDIS_URL` | `redis://redis:6379` |

## Common commands

```bash
docker compose --profile tools up -d          # also start Adminer: http://localhost:8081
docker compose exec db psql -U postgres -d appdb
docker compose exec redis redis-cli
docker compose logs -f app
docker compose config                         # show the final config with variables filled in
docker compose down                           # stop (data kept)
docker compose down -v                        # stop and DELETE all data
```

## Back up the database

```bash
docker compose exec -T db pg_dump -U postgres appdb | gzip > backup-$(date +%F).sql.gz

# Restore
gunzip -c backup-2026-01-01.sql.gz | docker compose exec -T db psql -U postgres -d appdb
```

`-T` disables the pseudo-terminal so piping works.
