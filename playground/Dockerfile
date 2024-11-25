FROM crystallang/crystal:latest-alpine AS builder
WORKDIR /opt/app
COPY . /opt/app
RUN shards update
RUN crystal build --release --static ./web.cr -o ./bin/web


FROM alpine:latest
RUN apk --no-cache add ca-certificates
WORKDIR /root/
COPY --from=0 /opt/app/bin/web .
COPY --from=0 /opt/app/public ./public
CMD ["./web"]
