# Build Project Skill

Build JoobQUI (the server and the console) for development or production.

## Usage

```
/build-project [dev|release|console|docker]
```

## Commands

### Development Build

```bash
shards build joobqui-selfhosted                  # bin/joobqui-selfhosted
# the same as: crystal build src/self_hosted.cr -o bin/joobqui-selfhosted
shards build                            # every target in shard.yml (bin/joobqui-selfhosted)
```

### Production Build

```bash
shards build joobqui-selfhosted --release
# the Docker build also passes --static: shards build joobqui-selfhosted --release --static
```

### Console Build

The server serves the built console under `/ui/` from `JOOBQUI_UI_DIR` (default `public/ui`):

```bash
(cd frontend && pnpm install && NUXT_APP_BASE_URL=/ui/ NUXT_PUBLIC_MOCK_MODE=false pnpm generate)
# output: frontend/.output/public  ->  JOOBQUI_UI_DIR=frontend/.output/public
```

### Docker Build

The image builds the console and the server (not the demo worker). `azutoolkit/joobq-pro` is private, so pass a token that can read it as a BuildKit secret:

```bash
export GITHUB_TOKEN=...
docker build -f Dockerfile.selfhosted --secret id=github_token,env=GITHUB_TOKEN -t joobqui .
```

## Pre-Build Steps

### Install Dependencies

```bash
shards install          # needs read access to azutoolkit/joobq-pro
```

### Update Dependencies

```bash
shards update
```

### Format Code

```bash
crystal tool format
```

## Run After Build

Nothing is required: a fresh start runs the setup wizard (`JOOBQUI_DATA_DIR` holds what it saves), and environment variables override it; run from the repository root (JoobQ's settings are read from `config/joobq.production.yml` relative to the working directory). The web process does not run job workers or fire schedules: start `./bin/joobqui-selfhosted --worker` for those (and `./bin/joobqui-selfhosted --demo-worker` for the demo workflows). `.env.example` lists every variable.

### Development

```bash
DATABASE_URL=postgres://localhost:5432/joobqui_dev SESSION_SECRET=$(openssl rand -hex 32) \
  HOST=127.0.0.1 PORT=8080 JOOBQUI_UI_DIR=frontend/.output/public ./bin/joobqui-selfhosted
# the server listens on PORT (4000 when unset): http://localhost:8080/ redirects to /ui/
```

### First Account

Sign-up through the API is closed by default (`JOOBQUI_SIGNUP`), so make the first account from the command line, with the same environment:

```bash
./bin/joobqui-selfhosted accounts:create you@example.com yourname     # asks for the password, or reads JOOBQUI_ACCOUNT_PASSWORD; the first account is an admin
```

### Docker Run

```bash
docker run -p 8080:8080 \
  -e PORT=8080 \
  -e DATABASE_URL="postgres://user:pass@db:5432/joobqui" \
  -e SESSION_SECRET="your-secret-key" \
  -e REDIS_HOST="redis" \
  -e REDIS_PORT="6379" \
  joobqui
```

The image's last stage copies `bin/`, `public/` and `config/` into `/app` and runs as the user `joobqui`. The Dockerfile sets `CRYSTAL_ENV=production`, so JoobQ uses `config/joobq.production.yml` and the production start-up checks apply (pass `-e CRYSTAL_ENV=development` to opt out). In production set `SESSION_SECRET` to at least 32 random characters (the server refuses to start otherwise), `JOOBQUI_SECRETS_KEY` before anyone turns on two-factor authentication, and `JOOBQUI_CLIENT_IP_HEADER` behind a proxy. Jobs and schedules run in a separate worker process from the same image: `docker run ... joobqui ./joobqui --worker`.

## Deploy

### Fly.io

```bash
fly deploy --build-secret github_token="$GITHUB_TOKEN"
```

### View Logs

```bash
fly logs
```

## Common Build Issues

### Missing Shards

```
Error: can't find file 'azu'
```

**Fix:**
```bash
shards install
```

### Type Errors

```
Error: undefined method 'xxx' for YYY
```

**Check:**
1. Correct require statements in `src/joobqui.cr` and `src/api.cr`
2. Models use `struct` not `class`
3. A new API resource is created in `Api::Server#initialize` (`src/api/server.cr`)
4. A new route has a `summary:` (the OpenAPI spec needs it) and the right `role:`

### Linking Errors (macOS)

```
ld: library not found for -lssl
```

**Fix:**
```bash
brew install openssl
export PKG_CONFIG_PATH=/usr/local/opt/openssl/lib/pkgconfig
```

### PostgreSQL Connection

```
Error: could not connect to database
```

**Check:**
1. PostgreSQL is running
2. `DATABASE_URL` environment variable is set correctly
3. Database exists: `createdb joobqui_db`

### Redis Connection

```
Error: Error connecting to Redis
```

**Check:**
1. Redis is running: `redis-server`
2. `REDIS_HOST` and `REDIS_PORT` are correct
3. `REDIS_PASS` if authentication required

### The Console Shows a Blank Page or 404 Under /ui/

**Check:**
1. The console was generated with `NUXT_APP_BASE_URL=/ui/` (otherwise its asset paths are wrong)
2. `JOOBQUI_UI_DIR` points at the generated `.output/public` directory

## Build Optimization

### Debug Symbols

```bash
# Include debug symbols
crystal build src/self_hosted.cr -o bin/joobqui-selfhosted --debug
```
