# JoobQUI

**A Modern Web Interface for JoobQ Job Queue Management**

JoobQUI is a powerful, elegant web-based monitoring and management interface for [JoobQ](https://github.com/azutoolkit/joobq) – providing real-time insights and control over your job queues with a beautiful, intuitive dashboard.

---

## 🌟 Overview

JoobQUI transforms job queue management into a seamless experience. Built with Crystal and the Azu web framework, it offers a comprehensive suite of tools to monitor, manage, and debug your asynchronous job processing infrastructure.

### Why JoobQUI?

- **Real-Time Monitoring**: Live updates on job processing, queue statistics, and system health
- **Intuitive Dashboard**: Beautiful, modern UI with comprehensive metrics at a glance
- **Advanced Job Management**: Search, filter, retry, and manage jobs with ease
- **Queue Insights**: Detailed analytics for each queue including throughput and performance metrics
- **Error Tracking**: Comprehensive error monitoring with detailed stack traces and context
- **Scheduler Management**: View and manage recurring jobs and scheduled tasks
- **Secure Access**: Built-in authentication and session management
- **WebSocket Support**: Real-time log streaming and live updates

---

## ✨ Key Features

### 📊 Dashboard

- **Live Statistics**: Real-time job processing metrics
- **Queue Overview**: Monitor all queues at a glance
- **Performance Graphs**: Visualize job processing trends
- **System Health**: Track Redis connectivity and worker status

### 🔍 Job Management

- **Job Lookup**: Search for specific jobs by ID
- **Processing Queue**: Monitor currently running jobs
- **Delayed Jobs**: View and manage scheduled jobs
- **Retry Management**: Handle failed jobs with intelligent retry logic
- **Dead Letter Queue**: Investigate and reprocess permanently failed jobs

### 📈 Queue Operations

- **Queue Details**: Detailed statistics for each queue
- **Throttle Management**: Monitor and adjust queue throttling
- **Worker Allocation**: View worker distribution across queues
- **Performance Metrics**: Track processing rates and latency

### ⏰ Scheduler

- **Cron Jobs**: View and manage recurring scheduled tasks
- **Recurring Jobs**: Monitor periodic job execution
- **Next Execution Times**: Track when jobs will run next

### 🔴 Error Tracking

- **Error Dashboard**: Comprehensive error monitoring
- **Stack Traces**: Detailed debugging information
- **Error Statistics**: Track error rates and patterns
- **Error Filtering**: Filter by queue, job type, or time period

### 📝 Live Logs

- **Real-Time Streaming**: WebSocket-based log streaming
- **Log Filtering**: Filter logs by level, queue, or job type
- **Log Search**: Search through historical logs
- **Export Capabilities**: Download logs for analysis

### 🔐 Security

- **User Authentication**: Secure login system
- **Session Management**: Robust session handling
- **Account Management**: User profile and password management
- **Access Control**: Role-based permissions (when enabled)

---

## 🚀 Getting Started

### Prerequisites

- **Crystal**: >= 1.15.0
- **Redis**: >= 6.0
- **JoobQ**: Latest version
- **PostgreSQL**: >= 18 (for session storage)

### Installation

1. **Clone the repository:**

   ```bash
   git clone https://github.com/azutoolkit/joobqui.git
   cd joobqui
   ```

2. **Install dependencies:**

   ```bash
   shards install
   ```

3. **Configure your environment:**

   Create a configuration file or set environment variables:

   ```bash
   # Redis Configuration
   export REDIS_HOST=localhost
   export REDIS_PORT=6379
   export REDIS_POOL_SIZE=500
   export REDIS_TIMEOUT=0.2

   # Database Configuration (for sessions)
   export DATABASE_URL=postgresql://user:password@localhost:5432/joobqui

   # Application Configuration
   export JOOBQUI_PORT=3000
   export JOOBQUI_HOST=0.0.0.0
   ```

4. **Build the application:**

   ```bash
   crystal build src/app.cr -o bin/joobqui
   ```

5. **Run the application:**

   ```bash
   ./bin/joobqui
   ```

6. **Access the dashboard:**

   Open your browser and navigate to `http://localhost:3000`

---

## 📖 Usage

### Configuration

JoobQUI can be configured through YAML configuration files or environment variables. Example configuration:

```yaml
# config/joobq.production.yml
redis:
  host: localhost
  port: 6379
  pool_size: 500
  timeout: 0.2

server:
  port: 3000
  host: 0.0.0.0

session:
  secret: your-secret-key
  timeout: 24.hours
```

### Running in Development

```bash
crystal run src/app.cr
```

### Running in Production

```bash
# Build optimized binary
crystal build src/app.cr --release -o bin/joobqui

# Run with production config
./bin/joobqui
```

### Docker Deployment

`azutoolkit/joobq-pro` is a private repository, so building needs a token that can read it. It is passed as a
BuildKit secret and is never stored in the image:

```bash
# Build Docker image
export GITHUB_TOKEN=...   # read access to azutoolkit/joobq-pro
docker build --secret id=github_token,env=GITHUB_TOKEN -t joobqui .

# Run container
docker run -p 3000:3000 \
  -e REDIS_HOST=redis \
  -e DATABASE_URL=postgresql://user:pass@db:5432/joobqui \
  joobqui
```

### Fly.io Deployment

JoobQUI includes a `fly.toml` configuration for easy deployment:

```bash
# Login to Fly.io
fly auth login

# Deploy (the build needs read access to the private joobq-pro repository)
fly deploy --build-secret github_token="$GITHUB_TOKEN"
```

---

## 🎯 Features in Detail

### Dashboard Overview

The dashboard provides a comprehensive view of your job queue system:

- **Total Jobs Processed**: Lifetime statistics
- **Active Workers**: Current worker count across all queues
- **Queue Health**: Visual indicators for each queue
- **Processing Rate**: Jobs per second/minute/hour
- **Error Rate**: Failed job percentage
- **Queue Size**: Pending jobs in each queue

### Job Lookup

Search for specific jobs using various criteria:

- Search by Job ID (JID)
- Filter by queue name
- Filter by job status (enqueued, processing, completed, failed)
- View job payload and metadata
- Inspect job history and retry attempts

### Queue Management

Detailed queue operations:

- View all registered queues
- Monitor queue-specific metrics
- Adjust worker allocation
- Pause/resume queues
- Clear queues
- Reprocess jobs

### Scheduler Interface

Manage your scheduled jobs:

- View all cron-based jobs
- See recurring job schedules
- Monitor next execution times
- View job execution history
- Manually trigger scheduled jobs

### Error Monitoring

Comprehensive error tracking:

- Real-time error feed
- Error grouping and aggregation
- Stack trace inspection
- Error statistics and trends
- Retry failed jobs individually or in bulk
- Move errors to dead letter queue

---

## 🏗️ Architecture

JoobQUI is built with:

- **[Crystal](https://crystal-lang.org/)**: High-performance, type-safe language
- **[Azu Framework](https://azutoolkit.com/)**: Modern web framework for Crystal
- **[CQL](https://github.com/azutoolkit/cql)**: Type-safe ORM for Crystal
- **[Crinja](https://github.com/straight-shoota/crinja)**: Jinja2 template engine for Crystal
- **[JoobQ](https://github.com/azutoolkit/joobq)**: Background job processing library
- **WebSockets**: Real-time communication for live updates
- **Redis**: Job storage and caching
- **PostgreSQL 18**: Session and user data storage with improved performance and security

---

## 🧭 Operator console and API

JoobQUI also serves a Nuxt console (`frontend/`) for queues, dead letters, workers and durable
[joobq-pro workflows](https://github.com/azutoolkit/joobq-pro): a live workflow graph, event history with time
travel, and operator actions. It talks to a JSON + WebSocket API at `/api/v1`, defined in
[`frontend/docs/api-contract.md`](frontend/docs/api-contract.md).

```bash
# Build the console and serve it from the app under /ui/
(cd frontend && pnpm install && NUXT_APP_BASE_URL=/ui/ NUXT_PUBLIC_MOCK_MODE=false pnpm generate)
JOOBQUI_UI_DIR=frontend/.output/public ./bin/joobqui

# Scripts can use bearer tokens; the server stores only their SHA-256 hashes
echo -n "$TOKEN" | sha256sum        # put the hash in JOOBQUI_API_TOKENS (comma-separated)
curl -H "Authorization: Bearer $TOKEN" http://localhost:8080/api/v1/queues
```

Browsers sign in with the same accounts as the rest of the app. A workflow worker (`bin/joobqui-demo-worker`
shows one) runs the engine and publishes live events; without one the console still shows queues and dead letters.
`script/e2e` runs the whole stack under a real browser ([`frontend/docs/e2e.md`](frontend/docs/e2e.md)); `frontend/README.md` covers
the console's own development and mock mode.

## 🛠️ Development

### Project Structure

```
joobqui/
├── src/
│   ├── app.cr              # Application entry point
│   ├── endpoints/          # HTTP route handlers
│   ├── pages/              # Page components
│   ├── models/             # Data models
│   ├── services/           # Business logic
│   ├── repositories/       # Data access layer
│   └── channels/           # WebSocket channels
├── public/
│   ├── assets/             # Static assets (CSS, JS, images)
│   └── templates/          # Jinja templates
├── config/                 # Configuration files
├── jobs/                   # Example job definitions
└── spec/                   # Test files
```

### Running Tests

```bash
crystal spec
```

### Code Quality

```bash
# Run Crystal formatter
crystal tool format

# Run linter
ameba
```

### Contributing

We welcome contributions! Please follow these steps:

1. Fork the repository
2. Create your feature branch (`git checkout -b feature/amazing-feature`)
3. Write tests for your changes
4. Ensure all tests pass (`crystal spec`)
5. Format your code (`crystal tool format`)
6. Commit your changes (`git commit -am 'Add amazing feature'`)
7. Push to the branch (`git push origin feature/amazing-feature`)
8. Open a Pull Request

Please ensure your PR:

- Includes tests for new functionality
- Updates documentation as needed
- Follows Crystal coding conventions
- Includes a clear description of changes

---

## 📝 API Integration

JoobQUI exposes a REST API for programmatic access:

- **Health Check**: `GET /health`
- **Dashboard Stats**: `GET /api/dashboard`
- **Queue Status**: `GET /api/queues`
- **Job Lookup**: `GET /api/jobs/:id`
- **Retry Job**: `POST /api/jobs/:id/retry`
- **Delete Job**: `DELETE /api/jobs/:id`

See the [API Documentation](docs/API.md) for complete details.

---

## 🔧 Configuration Options

### Session Configuration

```crystal
Session.configure do
  store :postgresql
  timeout 24.hours
  secret ENV["SESSION_SECRET"]
end
```

### JoobQ Configuration

```crystal
JoobQ.configure do
  queue "default", 10, EmailJob
  queue "priority", 5, PriorityJob

  scheduler do
    cron("*/5 * * * *") { CleanupJob.perform }
    every 1.hour, ReportJob
  end
end
```

---

## 📦 Database Migration

### PostgreSQL 15 to 18 Upgrade

If you're upgrading from PostgreSQL 15 to 18, we've provided comprehensive migration tools:

#### Quick Migration Script

```bash
# Run the automated migration script
./scripts/migrate_postgres.sh
```

The script supports:

- ✅ Fly.io production deployments
- ✅ macOS local development
- ✅ Linux local development
- ✅ Automated backups
- ✅ Verification steps

#### Manual Migration

For detailed instructions, see:

- **[POSTGRES18_QUICK_REFERENCE.md](POSTGRES18_QUICK_REFERENCE.md)** - One-page quick reference
- **[POSTGRES_MIGRATION.md](POSTGRES_MIGRATION.md)** - Comprehensive migration guide
- **[MIGRATION_CHECKLIST.md](MIGRATION_CHECKLIST.md)** - Printable migration checklist

The documentation includes:

- **Pre-migration checklist** and backup procedures
- **Multiple migration methods** (in-place, blue-green, fresh install)
- **Post-migration verification** steps
- **Rollback procedures** if needed
- **Troubleshooting guide** for common issues

**Key Benefits of PostgreSQL 18:**

- Improved query performance and optimization
- Enhanced security features
- Better JSON support and indexing
- Extended long-term support

**Compatibility:** JoobQUI is fully compatible with PostgreSQL 18. The `crystal-pg` driver (v0.29.0) and CQL ORM support the latest PostgreSQL version.

---

## 🚢 Deployment

### Environment Variables

Required environment variables for production:

```bash
# Redis
REDIS_HOST=your-redis-host
REDIS_PORT=6379
REDIS_PASS=your-redis-password

# Database
DATABASE_URL=postgresql://user:pass@host:5432/dbname

# Application
JOOBQUI_PORT=3000
JOOBQUI_HOST=0.0.0.0
SESSION_SECRET=your-long-random-secret

# Optional
REDIS_POOL_SIZE=500
REDIS_TIMEOUT=0.2
```

### Performance Tuning

For high-traffic deployments:

- Increase Redis pool size (`REDIS_POOL_SIZE`)
- Use connection pooling for PostgreSQL
- Deploy multiple instances behind a load balancer
- Use Redis Sentinel or Cluster for high availability
- Enable caching for frequently accessed data

---

## 📊 Monitoring

JoobQUI itself can be monitored through:

- Health check endpoint: `/health`
- Prometheus metrics (when JoobQ Pro is enabled)
- Application logs in `logs/` directory
- Redis monitoring tools
- PostgreSQL query performance

---

## 🤝 Support

- **Issues**: [GitHub Issues](https://github.com/azutoolkit/joobqui/issues)
- **Discussions**: [GitHub Discussions](https://github.com/azutoolkit/joobqui/discussions)
- **Documentation**: [Full Documentation](https://azutoolkit.com/joobqui)
- **JoobQ Documentation**: [JoobQ Docs](https://github.com/azutoolkit/joobq)

---

## 📄 License

JoobQUI is released under the [MIT License](LICENSE).

---

## 👥 Contributors

- **[Elias J. Perez](https://github.com/eliasjpr)** - Creator and Maintainer

---

## 🙏 Acknowledgments

- [JoobQ](https://github.com/azutoolkit/joobq) - The powerful job queue system that powers this UI
- [Azu Framework](https://azutoolkit.com/) - Modern web framework for Crystal
- [Crystal Language](https://crystal-lang.org/) - Fast, type-safe compiled language
- The Crystal community for their continuous support

---

## 🗺️ Roadmap

- [ ] Advanced filtering and search capabilities
- [ ] Job comparison and diff views
- [ ] Custom dashboard widgets
- [ ] Email/Slack notifications for critical events
- [ ] Job execution timeline visualization
- [ ] API rate limiting and authentication
- [ ] Multi-tenancy support
- [ ] Enhanced metrics and analytics
- [ ] Job dependency graphs
- [ ] Batch operations interface

---

**Made with ❤️ using Crystal**
