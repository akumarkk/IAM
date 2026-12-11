# Keycloak image for use with an external (managed) PostgreSQL database.
#
# Build:
#   docker build -t keycloak-custom:latest .
#
# Run (DB and admin settings are supplied at runtime, never baked in):
#   docker run -d -p 8080:8080 -p 9000:9000 \
#     -e KC_DB_URL="jdbc:postgresql://<host>:5432/keycloak?sslmode=require" \
#     -e KC_DB_USERNAME=<user> \
#     -e KC_DB_PASSWORD=<password> \
#     -e KC_HOSTNAME=https://auth.example.com \
#     -e KC_BOOTSTRAP_ADMIN_USERNAME=admin \
#     -e KC_BOOTSTRAP_ADMIN_PASSWORD=<admin-password> \
#     keycloak-custom:latest

ARG KEYCLOAK_VERSION=26.0

# ---------- Stage 1: build an optimized Keycloak distribution ----------
FROM quay.io/keycloak/keycloak:${KEYCLOAK_VERSION} AS builder

# Build-time options: fixed into the optimized server.
ENV KC_DB=postgres \
    KC_HEALTH_ENABLED=true \
    KC_METRICS_ENABLED=true

WORKDIR /opt/keycloak
RUN /opt/keycloak/bin/kc.sh build

# ---------- Stage 2: runtime image ----------
FROM quay.io/keycloak/keycloak:${KEYCLOAK_VERSION}

COPY --from=builder /opt/keycloak/ /opt/keycloak/

# Runtime defaults. Override with -e as needed.
#  - KC_HTTP_ENABLED: TLS is expected to terminate at a load balancer / ingress.
#  - KC_PROXY_HEADERS: trust X-Forwarded-* headers from that proxy.
ENV KC_HTTP_ENABLED=true \
    KC_PROXY_HEADERS=xforwarded \
    KC_DB_POOL_MIN_SIZE=5 \
    KC_DB_POOL_MAX_SIZE=20 \
    KC_LOG_LEVEL=info

EXPOSE 8080 9000

# Readiness probe on the management port (the base image has no curl).
HEALTHCHECK --interval=30s --timeout=5s --start-period=90s --retries=3 \
  CMD bash -c 'exec 3<>/dev/tcp/127.0.0.1/9000 && \
      printf "GET /health/ready HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n" >&3 && \
      grep -q "HTTP/1.1 200" <&3' || exit 1

ENTRYPOINT ["/opt/keycloak/bin/kc.sh"]
CMD ["start", "--optimized"]
