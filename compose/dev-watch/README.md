# Compose: Development with Live Reload (Compose Watch)

One Dockerfile with a `dev` and a `prod` target. In development, Compose Watch keeps
the container in sync with your files. No bind mounts, so no `node_modules` or
file-permission problems, and it is fast on macOS and Windows too.

## Requirements

- Docker Compose 2.22 or newer (`docker compose version`)
- A Node.js project with `src/`, a `dev` script (e.g. `nodemon`, `vite`, `next dev`) and a `build` script producing `dist/server.js`
- The dev server must listen on `0.0.0.0:3000`

## Usage

```bash
docker compose up --watch
```

Edit a file in `src/` and watch the logs: the file is synced and the dev server reloads.
Change `package.json` and the image is rebuilt automatically.

## What each watch action does

| Action | When to use |
|--------|-------------|
| `sync` | Source files the dev server reloads by itself |
| `sync+restart` | Files read only at startup (config) |
| `rebuild` | Dependency manifests: new packages need a new image |

## Build the production image from the same Dockerfile

```bash
docker build --target prod -t myapp:1.0 .
```
