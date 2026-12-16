# --- Stage 1: Build React Frontend ---
FROM node:24-alpine AS frontend-builder
WORKDIR /app/web

# Enable corepack so pnpm matches packageManager (pnpm@11.0.1) in web/package.json
RUN corepack enable

# Copy dependency manifests first to cache pnpm install across code changes
COPY web/package.json web/pnpm-lock.yaml ./
RUN pnpm install --frozen-lockfile

# Copy frontend source and compile to /app/server/frontend/dist
COPY web/ ./
RUN pnpm release


# --- Stage 2: Build Go Backend ---
FROM golang:1.27.4-alpine AS backend-builder
WORKDIR /app

# Cache Go module downloads separately from source code changes
COPY go.mod go.sum ./
RUN go mod download

# Copy backend source and inject the compiled frontend from Stage 1 for //go:embed dist/*
COPY . .
COPY --from=frontend-builder /app/server/frontend/dist ./server/frontend/dist

ARG APP_VERSION=26.12.0

# Build a stripped, statically linked binary
# Build a stripped, statically linked binary with required version metadata
RUN CGO_ENABLED=0 GOOS=linux go build \
    -ldflags="-s -w -X github.com/usememos/memos/internal/version.Version=26.12.0" \
    -o /app/memos ./cmd/memos


# --- Stage 3: Minimal Production Runtime ---
FROM alpine:3.21
WORKDIR /var/opt/memos

# Install root CA certificates & timezone data, and create a non-root user
RUN apk add --no-cache ca-certificates tzdata && \
    adduser -D -u 10001 memos && \
    chown -R memos:memos /var/opt/memos

# Copy only the compiled binary from Stage 2
COPY --from=backend-builder /app/memos /usr/local/bin/memos

# Drop root privileges
USER memos

EXPOSE 5230

# Health check hitting the native /healthz endpoint found in server/server.go
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
    CMD wget -qO- http://localhost:5230/healthz || exit 1

# Exec form ensures memos runs as PID 1 and receives SIGTERM for graceful shutdown
ENTRYPOINT ["/usr/local/bin/memos"]