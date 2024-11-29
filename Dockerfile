FROM crystallang/crystal:latest-alpine AS builder
WORKDIR /opt/app
COPY . /opt/app
RUN apk update
RUN apk add --no-cache openssh-client git
RUN git config --global credential.helper store
RUN git credential approve <<EOF
protocol=https
host=github.com
username=eliasjpr
password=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
EOF
RUN shards install
RUN crystal build --release --static ./app.cr -o ./joobq --verbose



FROM alpine:latest
RUN apk --no-cache add ca-certificates
# Install tzdata
RUN apk update
RUN apk add --no-cache tzdata
# Set the timezone (optional, replace with your desired timezone)
ENV TZ=America/New_York
WORKDIR /root/
COPY --from=builder /opt/app/joobq .
COPY --from=builder /opt/app/public ./public
CMD ["./joobq"]
