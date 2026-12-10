# Docker Guide

A practical Docker reference: core concepts, commands, production-ready
Dockerfile templates for popular frameworks, and best practices.
Every example is complete and ready to copy and paste.

**In a hurry?** Open the [Cheatsheet](CHEATSHEET.md).
**Learning?** Read the docs in order, then practice with the [Hands-On Labs](docs/13-hands-on-labs.md).

## Documentation

### Fundamentals

1. [Core Concepts](docs/01-core-concepts.md)
2. [Images and Containers](docs/02-images-and-containers.md)
3. [Volumes and Networks](docs/03-volumes-and-networks.md)
4. [Docker Compose](docs/04-docker-compose.md)
5. [Cleanup and Troubleshooting](docs/05-cleanup-and-troubleshooting.md)
6. [Dockerfile Best Practices](docs/06-dockerfile-best-practices.md)

### Going further

7. [BuildKit, Buildx and Multi-Platform Builds](docs/07-buildkit-and-multi-platform.md): heredocs, secret/SSH/cache mounts, amd64 + arm64, CI cache, Bake
8. [Security Hardening](docs/08-security-hardening.md): capabilities, read-only containers, limits, the UFW bypass, runtime secrets, rootless, SBOM and signing
9. [Advanced Compose](docs/09-compose-advanced.md): `.env` vs `env_file`, overrides, profiles, Watch, anchors, healthchecks for common services
10. [Debugging and Inspection](docs/10-debugging-and-inspection.md): exit codes, `--format` recipes, distroless debugging, network debugging, layer analysis
11. [Registries and CI/CD](docs/11-registries-and-ci-cd.md): tagging strategy, registry logins, GitHub Actions pipeline, deploying over SSH
12. [How Docker Works and Gotchas](docs/12-internals-and-gotchas.md): namespaces, cgroups, layers, and the surprises they cause
13. [Hands-On Labs](docs/13-hands-on-labs.md): 13 exercises, a skills self-check and interview questions

### Security

- **Ch 8** [Security Hardening](docs/08-security-hardening.md): how to *run* containers safely
- **Ch 14** [Docker Security: The Complete Guide](docs/14-docker-security.md): threat model, image, build, runtime (seccomp, AppArmor, SELinux), network, secrets, daemon and host hardening, Falco, incident response, checklist by phase
- **Ch 15** [Image Scanning and Signing](docs/15-image-scanning-and-signing.md): Trivy, Grype, Docker Scout, triage and ignore files, SBOMs, cosign (key pair and keyless), attestations, provenance, verify before deploy

Security toolkit in [security/](security): container audit script, signature verify-and-pull,
build-scan-sign CI pipeline, hardened Compose and `daemon.json`, Docker socket proxy, auditd rules.

## Dockerfile Templates

| Framework | Template | Default port |
|-----------|----------|--------------|
| Node.js (Express) | [templates/node-express](templates/node-express) | 3000 |
| React (Vite) | [templates/react-vite](templates/react-vite) | 8080 |
| Angular | [templates/angular](templates/angular) | 8080 |
| Next.js | [templates/nextjs](templates/nextjs) | 3000 |
| FastAPI | [templates/python-fastapi](templates/python-fastapi) | 8000 |
| Flask | [templates/python-flask](templates/python-flask) | 5000 |
| Django | [templates/python-django](templates/python-django) | 8000 |
| Spring Boot (Maven) | [templates/java-spring-maven](templates/java-spring-maven) | 8080 |
| Spring Boot (Gradle) | [templates/java-spring-gradle](templates/java-spring-gradle) | 8080 |
| ASP.NET Core | [templates/dotnet](templates/dotnet) | 8080 |
| Go | [templates/go](templates/go) | 8080 |
| Laravel | [templates/php-laravel](templates/php-laravel) | 8080 |
| Ruby on Rails | [templates/ruby-rails](templates/ruby-rails) | 3000 |

## Production Examples

Complete Dockerfiles with every best practice applied:

- [Node.js](production-examples/node-production)
- [FastAPI](production-examples/fastapi-production)

## Compose

- [App + PostgreSQL](compose/app-with-postgres): the minimal setup
- [App + PostgreSQL + Redis + Adminer](compose/app-postgres-redis): networks, profiles, anchors, log rotation, backups
- [Development with live reload](compose/dev-watch): Compose Watch with `dev` and `prod` Dockerfile targets

## How to Use a Template

1. Copy the template's `Dockerfile` and `.dockerignore` (plus `nginx.conf` for React/Angular) into your project root.
2. Replace any placeholder values noted in the template's README (project names, entry files).
3. Build and run:

```bash
docker build -t myapp .
docker run -d --name myapp -p 8080:8080 myapp
```

## Repository Structure

```
docker-guide/
├── docs/                    Step-by-step guide
├── templates/               One Dockerfile per framework
├── production-examples/     Fully hardened Dockerfiles
├── compose/                 Multi-container setups
├── security/                Audit and verify scripts, hardened configs, signing CI pipeline
├── scripts/                 Lint script and shell shortcuts
├── CHEATSHEET.md            One-page command reference
└── .github/workflows/       CI: lints every Dockerfile, scans for misconfigurations and secrets
```

## Shell Shortcuts

Add this to `~/.bashrc` or `~/.zshrc`:

```bash
source /path/to/docker-guide/scripts/docker-aliases.sh
```

Then run `dhelp`. Includes `dps` (clean table), `dsh` (shell into any container),
`dwhy` (why did it stop?), `dnet` (network toolbox), `dclean` (safe cleanup) and more.

## Top 10 Tips

1. Bind container ports to `127.0.0.1` unless they must be public: Docker bypasses UFW/firewalld.
2. Turn on log rotation in `/etc/docker/daemon.json`, or container logs will eventually fill the disk.
3. Use exec-form `CMD ["app"]` and `--init`, so `docker stop` is instant instead of taking 10 seconds.
4. Apps in containers must listen on `0.0.0.0`, and reach other containers by service name, never `localhost`.
5. Copy dependency files and install them *before* copying source code: rebuilds go from minutes to seconds.
6. `depends_on` doesn't wait for readiness. Add a healthcheck and `condition: service_healthy`.
7. Never put secrets in `ENV`, `ARG` or `COPY`. Use `--mount=type=secret` at build time and files at runtime.
8. Building on an Apple Silicon Mac for an amd64 server? Use `--platform linux/amd64` or build multi-platform.
9. `docker compose down -v` and `docker volume prune` delete data. Run `docker system df` before any prune.
10. When stuck: `docker ps -a` → `docker logs` → exit code → `docker run --rm -it --entrypoint sh image`.

## Top Security Tips

1. Access to the Docker socket (or the `docker` group) is root on the host. Never mount it into containers; use a [socket proxy](security/compose.socket-proxy.yaml).
2. Never `--privileged`. Run as non-root, `--cap-drop ALL`, `--read-only`, `no-new-privileges`.
3. Scan every image in CI and fail on fixable HIGH/CRITICAL: `trivy image --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1`.
4. Rebuild images weekly. New CVEs appear in images that were clean last week.
5. Sign images in CI (keyless cosign) and verify by **digest** before deploying: [verify-and-pull.sh](security/verify-and-pull.sh).
6. Secrets go in BuildKit secret mounts at build time and secret files at runtime. Never in `ENV`, `ARG` or layers.
7. Audit what is running now: `./security/audit-containers.sh`.

## Lint All Dockerfiles Locally

```bash
./scripts/lint-all.sh
```

Requires Docker. Uses [Hadolint](https://github.com/hadolint/hadolint) with the rules in `.hadolint.yaml`.

## License

[MIT](LICENSE)
