FROM crystallang/crystal:latest-alpine AS builder
WORKDIR /opt/app
COPY . /opt/app
RUN apk update
RUN apk add --no-cache openssh-client git
RUN shards install
RUN shards build --release --static --verbose

FROM alpine:latest
RUN apk --no-cache add ca-certificates
# Install tzdata
RUN apk update
RUN apk add --no-cache tzdata
# Set the timezone (optional, replace with your desired timezone)
ENV TZ=America/New_York
WORKDIR /root/
COPY --from=builder /opt/app/bin .
COPY --from=builder /opt/app/public ./public
CMD ["./joobqui"]
