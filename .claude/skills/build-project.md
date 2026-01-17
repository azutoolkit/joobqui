# Build Project Skill

Build JoobQUI for development or production.

## Usage

```
/build-project [dev|release|docker]
```

## Commands

### Development Build

```bash
crystal build src/app.cr -o bin/joobqui
```

### Production Build

```bash
crystal build src/app.cr --release -o bin/joobqui
```

### Static Production Build

```bash
crystal build src/app.cr --release --static -o bin/joobqui
```

### Docker Build

```bash
docker build -t joobqui .
```

## Pre-Build Steps

### Install Dependencies

```bash
shards install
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

### Development

```bash
./bin/joobqui
# Application runs on http://localhost:8080
```

### With Environment Variables

```bash
DATABASE_URL="postgres://..." REDIS_HOST="localhost" ./bin/joobqui
```

### Docker Run

```bash
docker run -p 8080:8080 \
  -e DATABASE_URL="postgres://user:pass@db:5432/joobqui" \
  -e SESSION_SECRET="your-secret-key" \
  -e REDIS_HOST="redis" \
  -e REDIS_PORT="6379" \
  joobqui
```

## Deploy

### Fly.io

```bash
fly deploy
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
1. Correct require statements in `src/joobqui.cr`
2. Models use `struct` not `class`
3. Response types match endpoint declarations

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

## Build Optimization

### Debug Symbols

```bash
# Include debug symbols
crystal build src/app.cr -o bin/joobqui --debug

# Generate DWARF file separately
crystal build src/app.cr -o bin/joobqui --emit dwarf
```

### Cross Compilation

```bash
# Build for Linux on macOS (requires Docker)
docker run --rm -v $(pwd):/app -w /app crystallang/crystal:latest \
  crystal build src/app.cr --release --static -o bin/joobqui-linux
```
