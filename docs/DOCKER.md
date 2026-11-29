# Running Syphonic with Docker

This guide takes you from nothing to a running container, then covers the commands you will use
day to day, backups, troubleshooting, and what changes when you deploy. Every command here was run
against this project.

Run all commands from the project folder (the one with `Dockerfile` in it).

---

## 1. The five ideas you need

| Docker term | What it is | Closest thing you already know |
|---|---|---|
| **Image** | A frozen, read-only package: Linux files + .NET runtime + the published app | The build output Vercel makes from your repo before it serves anything |
| **Container** | A running copy of an image. Stop it, delete it, start a new one: the image is unchanged | A running Uvicorn process, but isolated with its own file system |
| **Dockerfile** | The recipe that builds the image | `requirements.txt` + the build command, in one file |
| **Volume** | Storage that lives outside the container and survives it being deleted | The Postgres disk on Fly: the app can be redeployed, the data stays |
| **Compose** | A file (`compose.yaml`) describing how to run one or more containers | A `Procfile` / `fly.toml` for your laptop |

The key rule: **anything written inside a container is lost when the container is removed, unless it
is written to a volume.** That is why the SQLite database and the sign-in keys live on a volume.

---

## 2. What is in this project

| File | What it does |
|---|---|
| [Dockerfile](../Dockerfile) | Builds the image in two stages (see below) |
| [.dockerignore](../.dockerignore) | Keeps `bin/`, `obj/`, your local `syphonic.db`, `.env` and `.git` out of the build |
| [compose.yaml](../compose.yaml) | Runs the app on http://localhost:8080 with a data volume |
| [.env.example](../.env.example) | Template for your secrets. Copy it to `.env` (git ignores `.env`) |
| [Services/DatabaseHealthCheck.cs](../Services/DatabaseHealthCheck.cs) | Backs the `/healthz` endpoint |

### Practices built in, and why

| Practice | Where | Why it matters |
|---|---|---|
| Multi-stage build | `Dockerfile` | The 900 MB SDK only compiles. The shipped image holds just the runtime and the app (about 100 MB to download) |
| Restore before copying the source | `Dockerfile` | Docker caches each step. Editing a page reuses the cached package download, so rebuilds take seconds |
| NuGet cache mount | `Dockerfile` | Packages stay cached between builds even when the project file changes |
| Cross-platform build | `--platform=$BUILDPLATFORM` | Your Mac is ARM; most cloud servers are Intel/AMD. One Dockerfile builds both |
| Non-root user | `USER $APP_UID` | If the app were ever exploited, the attacker is not root inside the container |
| Read-only file system, no Linux capabilities | `compose.yaml` | The app can only write to its data volume and `/tmp` |
| Secrets from the environment, never in the image | `.env` + `compose.yaml` | The admin password is no longer in `appsettings.json`. Compose refuses to start without one |
| Data on a volume | `/app/data` | Database and keys survive rebuilds and `docker compose down` |
| Persistent sign-in keys | [Program.cs](../Program.cs) | Without this, every restart would sign every learner out |
| Health check | `/healthz` + `HEALTHCHECK` | Docker marks the container `healthy` only when the app answers and the database is reachable |
| Port bound to `127.0.0.1` | `compose.yaml` | Only your computer can reach it, not other devices on your Wi-Fi |
| Quiet production logs | `appsettings.json` | SQL statements are logged in Development only |

### How the two build stages work

```
Stage 1: build (mcr.microsoft.com/dotnet/sdk:10.0)        Stage 2: final (mcr.microsoft.com/dotnet/aspnet:10.0)
  copy Syphonic.csproj                                       create /app/data, owned by user "app"
  dotnet restore         (cached until packages change)      copy /app/publish from stage 1  <---+
  copy the source                                            run as "app" on port 8080           |
  dotnet publish -c Release -> /app/publish  ------------------------------------------------------+
  (this whole stage is thrown away)                          this is the image you run and ship
```

---

## 3. First run, step by step

### Step 1. Start Docker Desktop

Open **Docker Desktop** from Applications, or run:

```bash
open -a Docker
```

Wait until it says the engine is running, then check:

```bash
docker version          # shows both Client and Server: the engine is running
docker compose version
```

If `docker version` says `failed to connect to the docker API`, Docker Desktop is not running yet.

### Step 2. Create your secrets file

```bash
cp .env.example .env
```

Open `.env` and set a real `ADMIN_PASSWORD` (8 characters or more). This file is in `.gitignore`.
Never commit it.

### Step 3. Build and start

```bash
docker compose up --build -d
```

- `--build` rebuilds the image from your current code.
- `-d` (detached) runs it in the background and gives you the terminal back.

The first build downloads the .NET images and takes a minute or two. Later builds take seconds.

### Step 4. Check it is healthy

```bash
docker compose ps
```

Wait until the STATUS column says `(healthy)`, usually under 30 seconds. Then:

```bash
curl http://localhost:8080/healthz     # prints: Healthy
```

### Step 5. Open the app

Go to **http://localhost:8080**. Sign in as the admin with the email and password from `.env`, or
create a learner account.

On the first start the container creates a fresh database: migrations run, the 11 lessons are
seeded and the admin account is created. Your local `syphonic.db` from `dotnet run` is **not**
used; the container has its own (see section 6 to copy data between them).

### Step 6. Stop it

```bash
docker compose down
```

This removes the container but **keeps the volume**, so your accounts and progress are still there
next time you run `docker compose up -d`.

---

## 4. Everyday workflow

| You want to... | Run |
|---|---|
| Start (after the first time) | `docker compose up -d` |
| Rebuild after changing code | `docker compose up --build -d` |
| See the logs, live | `docker compose logs -f` (Ctrl+C stops watching; the app keeps running) |
| See only the last 50 lines | `docker compose logs --tail 50` |
| Check status and health | `docker compose ps` |
| Restart without rebuilding | `docker compose restart` |
| Stop, keeping data | `docker compose down` |
| Stop **and delete all data** | `docker compose down -v` (deletes the database volume) |
| Open a shell inside | `docker compose exec web bash` (type `exit` to leave) |
| Run one command inside | `docker compose exec web ls -la /app/data` |

**Keep using `dotnet run` for development.** It starts faster, and you can debug with breakpoints.
Use Docker to check that the app works the way it will run in production, before you deploy.

---

## 5. Command reference

### Images

```bash
docker build -t syphonic:local .                         # build an image and name it
docker build --platform linux/amd64 -t syphonic:amd64 .  # build for an Intel/AMD cloud server
docker images                                            # list images and their sizes
docker image history syphonic:local                      # size of each layer
docker rmi syphonic:amd64                                # delete an image
```

### Containers

```bash
docker ps                          # running containers
docker ps -a                       # including stopped ones
docker logs -f syphonic-web-1      # logs for one container
docker inspect syphonic-web-1      # full detail (environment, mounts, health)
docker inspect -f '{{.State.Health.Status}}' syphonic-web-1
docker stats                       # live CPU and memory use (Ctrl+C to quit)
docker stop syphonic-web-1
docker rm syphonic-web-1
```

Compose names containers `<project>-<service>-<number>`, so this app's container is `syphonic-web-1`.

### Running without compose

This shows what compose does for you:

```bash
docker run -d --name syphonic-manual \
  -p 127.0.0.1:8080:8080 \
  -e AdminSeed__Password='your-password' \
  -v syphonic_syphonic-data:/app/data \
  syphonic:local
```

- `-p host:container` publishes a port.
- `-e` sets an environment variable. The double underscore `__` means a nested setting, so
  `AdminSeed__Password` is `AdminSeed:Password`.
- `-v` mounts a volume.

### Volumes

```bash
docker volume ls                                  # this app's volume is syphonic_syphonic-data
docker volume inspect syphonic_syphonic-data
docker volume rm syphonic_syphonic-data           # deletes the data (the container must be removed first)
```

### Cleaning up disk space

```bash
docker system df          # what is using space
docker image prune        # delete unnamed (dangling) images left over from rebuilds
docker builder prune      # clear the build cache
```

`docker system prune -a --volumes` deletes everything Docker has stored, **including databases in
volumes**. Avoid it unless you mean it.

---

## 6. Backing up and restoring the database

The database and sign-in keys are in the `syphonic_syphonic-data` volume. Stop the app first, so
the backup does not catch SQLite halfway through a write.

**Back up** (creates `syphonic-backup.tgz` in the current folder):

```bash
docker compose stop
docker run --rm -v syphonic_syphonic-data:/data:ro -v "$PWD":/backup alpine \
  tar czf /backup/syphonic-backup.tgz -C /data .
docker compose start
```

**Restore**. This **replaces** everything in the volume:

```bash
docker compose stop
docker run --rm -v syphonic_syphonic-data:/data -v "$PWD":/backup alpine \
  sh -c 'rm -rf /data/* && tar xzf /backup/syphonic-backup.tgz -C /data'
docker compose start
```

**Use your local development database in the container:**

```bash
docker compose stop
docker run --rm -v syphonic_syphonic-data:/data -v "$PWD":/src alpine \
  sh -c 'cp /src/syphonic.db /data/syphonic.db && rm -f /data/syphonic.db-wal /data/syphonic.db-shm && chown 1654:1654 /data/syphonic.db'
docker compose start
```

Learners stay signed in across restores only if the `keys` folder comes from the same volume. After
copying a database from elsewhere, everyone just signs in again.

Add `*.tgz` to `.gitignore` if you keep backups in the project folder.

---

## 7. Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `failed to connect to the docker API` | Docker Desktop is not running: `open -a Docker`, then wait |
| `required variable ADMIN_PASSWORD is missing a value` | You have no `.env`: `cp .env.example .env`, then set a password |
| `Bind for 127.0.0.1:8080 failed: port is already allocated` | Something else uses 8080. Run `lsof -i :8080`, or change the left side in `compose.yaml` to `"127.0.0.1:8090:8080"` and open :8090 |
| Status stays `(health: starting)` or turns `(unhealthy)` | Run `docker compose logs --tail 100` and read the `fail:` lines |
| Your code change does not appear | You started without `--build`. Run `docker compose up --build -d` |
| You signed in but the admin password from `.env` is rejected | The admin is created only on the first start. Changing `.env` later does nothing. Use the old password, or `docker compose down -v` for a fresh database (this deletes all data) |
| Log line `Failed to determine the https port for redirect` | Expected. The container serves plain HTTP; the hosting platform adds HTTPS in front |
| Log line `No XML encryptor configured` | Expected. The sign-in keys are stored unencrypted on the volume, readable only by the app user. Fine for now; see the deploy notes |
| Want to see the real error page | Set `ASPNETCORE_ENVIRONMENT=Development` in `.env`, then `docker compose up -d`. Set it back afterwards |

---

## 8. When you deploy (later)

Hosting is deferred until the app is feature-complete, so treat this as a preview. The image is
already ready for a platform such as Fly.io:

1. **Build for the server's CPU.** `docker build --platform linux/amd64 -t syphonic .` (Fly's
   `fly deploy` builds it for you from the same Dockerfile).
2. **Secrets go to the platform, not the image.** For example,
   `fly secrets set AdminSeed__Password=...`. This is the same idea as `.env`.
3. **Mount a persistent volume at `/app/data`** while still on SQLite. A Fly volume works like the
   compose volume.
4. **Point health checks at `/healthz`** on port 8080.
5. **Trust the proxy's HTTPS header.** Set `ASPNETCORE_FORWARDEDHEADERS_ENABLED=true` so the app
   knows requests arrived over HTTPS. Set it only when the app sits behind the platform's proxy.
6. **Moving to Postgres later** removes the need for a database volume. Only the keys need to
   persist then, or they can be stored in the database. That switch is on the pre-deploy
   checklist.
