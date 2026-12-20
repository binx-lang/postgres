#!/bin/sh
# Runs the package's tests against a real PostgreSQL in Docker, with
# coverage: ./test.sh [binx test arguments]
#
# PostgreSQL 17 by default; another version with PG_VERSION=15 ./test.sh,
# and every supported version, one after the other, with ./test.sh --all.
# The server listens on 127.0.0.1:55432, with TLS (testdata's certificates)
# and one user per login method (testdata/init.sql, testdata/pg_hba.conf).
# A standby streaming from it listens on 127.0.0.1:55433.
set -eu
cd "$(dirname "$0")"

# Every PostgreSQL version still supported by its developers.
if [ "${1:-}" = "--all" ]; then
  shift
  for v in 14 15 16 17 18; do
    echo "== PostgreSQL $v"
    PG_VERSION=$v ./test.sh "$@"
  done
  exit 0
fi

version=${PG_VERSION:-17}
export PG_VERSION=$version
name=binx-postgres-test
standby=binx-postgres-standby
net=binx-postgres-net
docker rm -fv "$name" "$standby" >/dev/null 2>&1 || true
docker network rm "$net" >/dev/null 2>&1 || true
docker network create "$net" >/dev/null
docker run -d --name "$name" --network "$net" -p 127.0.0.1:55432:5432 \
  -e POSTGRES_PASSWORD=admin -e POSTGRES_HOST_AUTH_METHOD=scram-sha-256 \
  -v "$PWD/testdata:/testdata:ro" "postgres:$version-alpine" \
  sh -c 'cp /testdata/server.pem /testdata/server.key /testdata/ca.pem /tmp/ \
    && chown postgres /tmp/server.key && chmod 600 /tmp/server.key \
    && cp /testdata/init.sql /docker-entrypoint-initdb.d/ \
    && exec docker-entrypoint.sh postgres -c ssl=on -c ssl_cert_file=/tmp/server.pem \
       -c ssl_key_file=/tmp/server.key -c ssl_ca_file=/tmp/ca.pem -c hba_file=/testdata/pg_hba.conf' >/dev/null
trap 'docker rm -fv "$name" "$standby" >/dev/null 2>&1; docker network rm "$net" >/dev/null 2>&1' EXIT
i=0
until docker exec "$name" pg_isready -q -h 127.0.0.1 -U postgres 2>/dev/null && \
      docker exec "$name" psql -qtA -U postgres -c "select 1 from pg_database where datname = 'shop'" 2>/dev/null | grep -q 1; do
  i=$((i + 1)); [ "$i" -gt 120 ] && { docker logs "$name"; exit 1; }
  sleep 0.5
done
# The standby: a copy of the server, then following it.
docker run -d --name "$standby" --network "$net" -p 127.0.0.1:55433:5432 --user postgres \
  -e PGPASSWORD="replica secret" -v "$PWD/testdata:/testdata:ro" "postgres:$version-alpine" \
  sh -c "until pg_basebackup -h $name -U replicator -D /tmp/standby -R -X stream; do rm -rf /tmp/standby; sleep 1; done \
    && chmod 700 /tmp/standby && exec postgres -D /tmp/standby -c hba_file=/testdata/pg_hba.conf" >/dev/null
i=0
until docker exec "$standby" psql -qtA -U postgres -c "select pg_is_in_recovery()" 2>/dev/null | grep -q t; do
  i=$((i + 1)); [ "$i" -gt 120 ] && { docker logs "$standby"; exit 1; }
  sleep 0.5
done

binx test --coverage --min 100 "$@"

# The example program runs too, against the same server.
if [ "$#" -eq 0 ]; then
  echo "examples/cities.bx"
  out=$(cd examples && DATABASE_URL="postgres://scram_user:p%40ss%3Aw%2Frd%20%C3%A9@127.0.0.1:55432/shop?sslmode=disable" binx run cities.bx)
  echo "$out" | sed 's/^/  /'
  echo "$out" | tail -1 | grep -qx "done"
fi
