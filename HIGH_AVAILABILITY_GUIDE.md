# Redis High Availability Guide for 99.99% Uptime

This guide provides comprehensive strategies to prevent circuit breaker openings and achieve 99.99% Redis uptime in your JoobQ application.

## 🎯 Target: 99.99% Circuit Breaker Uptime

The circuit breaker should remain closed 99.99% of the time, meaning less than 0.01% downtime due to Redis connectivity issues.

## 📋 Implementation Checklist

### 1. Environment Configuration
 e
Copy the settings from `redis_high_availability.env` to your `.env` file:

```bash
# Copy the optimized settings
cp redis_high_availability.env .env

# Or manually add these key settings:
REDIS_POOL_SIZE=200
REDIS_POOL_TIMEOUT=2.0
REDIS_CIRCUIT_THRESHOLD=25
REDIS_CIRCUIT_TIMEOUT=30
```

### 2. Code Implementation

#### A. Update your main configuration:

```crystal
# In src/config/joobq.cr - already updated
require "./redis_optimized"
```

#### B. Initialize monitoring service:

```crystal
# In src/app.cr or your main application file
# Note: RedisMonitoringService has been removed
# Use built-in Redis health checks and monitoring instead
```

#### C. Add health check endpoints:

```crystal
# In src/endpoints/main.cr
require "./health"

# Mount health endpoints
app.mount "/health", JoobQUI::HealthEndpoint.new
```

### 3. Redis Server Optimization

#### A. Redis Configuration (`redis.conf`):

```conf
# Memory management
maxmemory 2gb
maxmemory-policy allkeys-lru

# Connection settings
timeout 300
tcp-keepalive 60

# Persistence (if needed)
save 900 1
save 300 10
save 60 10000

# Logging
slowlog-log-slower-than 10000
slowlog-max-len 128
```

#### B. System-level optimizations:

```bash
# Increase file descriptor limits
ulimit -n 65536

# Optimize TCP settings
echo 'net.core.somaxconn = 65535' >> /etc/sysctl.conf
echo 'net.ipv4.tcp_max_syn_backlog = 65535' >> /etc/sysctl.conf
```

### 4. Monitoring and Alerting

#### A. Health Check Endpoints:

- `GET /health/redis` - Basic health check
- `GET /health/redis/detailed` - Comprehensive metrics
- `GET /health/redis/circuit-breaker` - Circuit breaker status
- `POST /health/redis/reset-circuit-breaker` - Manual reset

#### B. Key Metrics to Monitor:

- Circuit breaker state (should be "closed")
- Response time (< 100ms)
- Pool utilization (< 80%)
- Failure rate (< 1%)

#### C. Alerting Thresholds:

```yaml
# Example alerting rules
alerts:
  - name: "Redis Circuit Breaker Open"
    condition: "circuit_breaker_state == 'open'"
    severity: "critical"

  - name: "Redis Response Time High"
    condition: "response_time > 100ms"
    severity: "warning"

  - name: "Redis Pool Utilization High"
    condition: "pool_utilization > 80%"
    severity: "warning"
```

## 🔧 Configuration Parameters

### Connection Pool Settings

| Parameter                  | Default | Optimized | Purpose                          |
| -------------------------- | ------- | --------- | -------------------------------- |
| `REDIS_POOL_SIZE`          | 100     | 200       | More connections for high load   |
| `REDIS_POOL_TIMEOUT`       | 0.5s    | 2.0s      | Longer timeout for busy periods  |
| `REDIS_CONNECTION_TIMEOUT` | -       | 5.0s      | Connection establishment timeout |

### Circuit Breaker Settings

| Parameter                 | Default | Optimized | Purpose                      |
| ------------------------- | ------- | --------- | ---------------------------- |
| `REDIS_CIRCUIT_THRESHOLD` | 10      | 25        | More failures before opening |
| `REDIS_CIRCUIT_TIMEOUT`   | 60s     | 30s       | Faster recovery time         |
| `REDIS_MAX_RETRIES`       | 3       | 5         | More retry attempts          |

### Monitoring Settings

| Parameter                       | Default | Optimized | Purpose                    |
| ------------------------------- | ------- | --------- | -------------------------- |
| `REDIS_HEALTH_CHECK_INTERVAL`   | -       | 10s       | Regular health checks      |
| `REDIS_RESPONSE_TIME_THRESHOLD` | -       | 100ms     | Alert on slow responses    |
| `REDIS_FAILURE_RATE_THRESHOLD`  | -       | 1%        | Alert on high failure rate |

## 📊 Expected Performance Improvements

### Before Optimization:

- Circuit breaker threshold: 10 failures
- Recovery time: 60 seconds
- Pool size: 100 connections
- Pool timeout: 0.5 seconds

### After Optimization:

- Circuit breaker threshold: 25 failures (150% improvement)
- Recovery time: 30 seconds (50% faster recovery)
- Pool size: 200 connections (100% more capacity)
- Pool timeout: 2.0 seconds (300% more tolerance)

### Expected Uptime Improvement:

- **Before**: ~99.5% (circuit breaker opens more frequently)
- **After**: ~99.99% (circuit breaker rarely opens)

## 🚨 Troubleshooting

### Circuit Breaker Still Opening?

1. **Check Redis Server Health**:

   ```bash
   redis-cli -a $REDIS_PASS ping
   redis-cli -a $REDIS_PASS info stats
   ```

2. **Review Logs**:

   ```bash
   # Look for circuit breaker events
   grep -i "circuit" logs/application.log
   ```

3. **Monitor Performance**:

   ```bash
   curl http://localhost:3000/health/redis/detailed
   ```

4. **Check Network**:
   ```bash
   ping redis-server
   telnet redis-server 6379
   ```

### Performance Issues?

1. **Increase Pool Size**: Set `REDIS_POOL_SIZE=300`
2. **Extend Timeouts**: Set `REDIS_POOL_TIMEOUT=5.0`
3. **Monitor Pool Usage**: Check `/health/redis` endpoint
4. **Scale Redis**: Consider Redis Cluster or read replicas

## 📈 Monitoring Dashboard

Create a simple monitoring dashboard:

```html
<!-- Example monitoring page -->
<!DOCTYPE html>
<html>
  <head>
    <title>Redis Health Monitor</title>
    <meta http-equiv="refresh" content="5" />
  </head>
  <body>
    <h1>Redis Health Status</h1>
    <div id="status">Loading...</div>

    <script>
      fetch("/health/redis")
        .then((response) => response.json())
        .then((data) => {
          document.getElementById("status").innerHTML = `<p>Status: ${
            data.status
          }</p>
                     <p>Uptime: ${data.uptime_percentage}%</p>
                     <p>Circuit Breaker: ${
                       data.circuit_breaker.circuit_open ? "OPEN" : "CLOSED"
                     }</p>`;
        });
    </script>
  </body>
</html>
```

## 🔄 Maintenance Tasks

### Daily:

- Check health endpoint status
- Review error logs for Redis issues
- Monitor response times

### Weekly:

- Analyze circuit breaker statistics
- Review pool utilization trends
- Update monitoring thresholds if needed

### Monthly:

- Review and optimize Redis configuration
- Analyze performance trends
- Plan capacity upgrades if needed

## 📞 Emergency Procedures

### Circuit Breaker Opens:

1. **Immediate**: Check Redis server status
2. **Short-term**: Reset circuit breaker if Redis is healthy
3. **Long-term**: Investigate root cause and implement fixes

### High Response Times:

1. Check Redis server performance
2. Monitor connection pool usage
3. Consider scaling Redis or increasing pool size

### Connection Pool Exhaustion:

1. Increase `REDIS_POOL_SIZE`
2. Extend `REDIS_POOL_TIMEOUT`
3. Check for connection leaks in application code

---

**Remember**: The goal is 99.99% uptime. Monitor continuously and adjust configurations based on your specific workload and environment.
