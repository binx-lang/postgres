#!/bin/sh
# Runs the package's tests against a real PostgreSQL 17 in Docker, with
# coverage: ./test.sh [binx test arguments]
# The server listens on 127.0.0.1:55432, with TLS (testdata's certificates)
# and one user per login method (testdata/init.sql, testdata/pg_hba.conf).
set -eu
cd "$(dirname "$0")"
name=binx-postgres-test
docker rm -f "$name" >/dev/null 2>&1 || true
docker run -d --name "$name" -p 127.0.0.1:55432:5432 \
  -e POSTGRES_PASSWORD=admin -e POSTGRES_HOST_AUTH_METHOD=scram-sha-256 \
  -v "$PWD/testdata:/testdata:ro" postgres:17-alpine \
  sh -c 'cp /testdata/server.pem /testdata/server.key /testdata/ca.pem /tmp/ \
    && chown postgres /tmp/server.key && chmod 600 /tmp/server.key \
    && cp /testdata/init.sql /docker-entrypoint-initdb.d/ \
    && exec docker-entrypoint.sh postgres -c ssl=on -c ssl_cert_file=/tmp/server.pem \
       -c ssl_key_file=/tmp/server.key -c ssl_ca_file=/tmp/ca.pem -c hba_file=/testdata/pg_hba.conf' >/dev/null
trap 'docker rm -f "$name" >/dev/null 2>&1' EXIT
i=0
until docker exec "$name" pg_isready -q -h 127.0.0.1 -U postgres 2>/dev/null && \
      docker exec "$name" psql -qtA -U postgres -c "select 1 from pg_database where datname = 'shop'" 2>/dev/null | grep -q 1; do
  i=$((i + 1)); [ "$i" -gt 120 ] && { docker logs "$name"; exit 1; }
  sleep 0.5
done
binx test --coverage --min 100 "$@"
