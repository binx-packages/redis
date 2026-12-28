#!/bin/sh
# Runs the package's tests against a real Redis in Docker, with coverage:
# ./test.sh [binx test arguments]
#
# Redis 7.4 by default; another one with REDIS_IMAGE=redis:6.2-alpine
# ./test.sh, and every supported version (Redis 6.2 to 8, and Valkey), one
# after the other, with ./test.sh --all.
#
# The server listens on 127.0.0.1:56379, and with TLS on 56380 (tests/data's
# certificates). The default user's password is "secret"; tests/data/users.acl
# adds "app" (a password with @, :, / and é) and "reader" (only reads). A
# Sentinel on 56381 watches it as the master "shop". A cluster of three
# masters listens on 46391, 46392 and 46393, each with a replica on 46394
# to 46396 (password "secret"; their cluster bus on those plus 10000).
set -eu
cd "$(dirname "$0")"

if [ "${1:-}" = "--all" ]; then
  shift
  for image in redis:6.2-alpine redis:7.2-alpine redis:7.4-alpine redis:8-alpine valkey/valkey:8-alpine; do
    echo "== $image"
    REDIS_IMAGE=$image ./test.sh "$@" || exit 1
  done
  exit 0
fi

image=${REDIS_IMAGE:-redis:7.4-alpine}
name=binx-redis-test
docker rm -fv "$name" "$name-sentinel" "$name-cluster" >/dev/null 2>&1 || true

# Both on the host's network, so the address the sentinel gives for the
# master (127.0.0.1:56379) is one the tests can reach.
docker run -d --name "$name" --network host \
  -v "$PWD/tests/data:/testdata:ro" "$image" \
  redis-server --bind 127.0.0.1 --port 56379 --tls-port 56380 \
    --tls-cert-file /testdata/server.pem --tls-key-file /testdata/server.key \
    --tls-ca-cert-file /testdata/ca.pem --tls-auth-clients no \
    --aclfile /testdata/users.acl --save "" --appendonly no >/dev/null

docker run -d --name "$name-sentinel" --network host "$image" sh -c '
    printf "bind 127.0.0.1\nport 56381\nsentinel monitor shop 127.0.0.1 56379 1\nsentinel auth-pass shop secret\nsentinel down-after-milliseconds shop 5000\n" > /tmp/s.conf
    exec redis-server /tmp/s.conf --sentinel' >/dev/null

docker run -d --name "$name-cluster" --network host "$image" sh -c '
    # Newer servers refuse a cluster bus without TLS unless told it is
    # reachable by trusted hosts only (here: 127.0.0.1).
    bus=""
    if grep -q cluster-bus-port-protected-mode "$(command -v redis-server)"; then
      bus="--cluster-bus-port-protected-mode no"
    fi
    for p in 46391 46392 46393 46394 46395 46396; do
      mkdir -p /data/$p
      redis-server --bind 127.0.0.1 --port $p --cluster-enabled yes --dir /data/$p \
        --cluster-config-file nodes.conf --requirepass secret --masterauth secret \
        --save "" --appendonly no --daemonize yes $bus
    done
    sleep 1
    redis-cli -a secret --no-auth-warning --cluster create \
      127.0.0.1:46391 127.0.0.1:46392 127.0.0.1:46393 \
      127.0.0.1:46394 127.0.0.1:46395 127.0.0.1:46396 --cluster-replicas 1 --cluster-yes
    exec tail -f /dev/null' >/dev/null

# KEEP=1 leaves the servers running afterwards, to run single test files.
if [ -z "${KEEP:-}" ]; then
  trap 'docker rm -fv "$name" "$name-sentinel" "$name-cluster" >/dev/null 2>&1' EXIT
fi

i=0
until docker exec "$name" redis-cli -p 56379 -a secret --no-auth-warning ping 2>/dev/null | grep -q PONG; do
  i=$((i + 1)); [ "$i" -gt 120 ] && { docker logs "$name"; exit 1; }
  sleep 0.5
done
i=0
until docker exec "$name-sentinel" redis-cli -p 56381 sentinel get-master-addr-by-name shop 2>/dev/null | grep -q .; do
  i=$((i + 1)); [ "$i" -gt 120 ] && { docker logs "$name-sentinel"; exit 1; }
  sleep 0.5
done

i=0
until docker exec "$name-cluster" redis-cli -p 46391 -a secret --no-auth-warning cluster info 2>/dev/null | grep -q "cluster_state:ok"; do
  i=$((i + 1)); [ "$i" -gt 120 ] && { docker logs "$name-cluster"; exit 1; }
  sleep 0.5
done

# The replicas, caught up with their masters.
for p in 46394 46395 46396; do
  i=0
  until docker exec "$name-cluster" redis-cli -p $p -a secret --no-auth-warning info replication 2>/dev/null | grep -q "master_link_status:up"; do
    i=$((i + 1)); [ "$i" -gt 120 ] && { docker logs "$name-cluster"; exit 1; }
    sleep 0.5
  done
done

# Every master knows its replicas (CLUSTER SLOTS lists them).
for p in 46391 46392 46393; do
  i=0
  until [ "$(docker exec "$name-cluster" redis-cli -p $p -a secret --no-auth-warning cluster nodes 2>/dev/null | grep -c slave)" -ge 3 ]; do
    i=$((i + 1)); [ "$i" -gt 120 ] && { docker logs "$name-cluster"; exit 1; }
    sleep 0.5
  done
done

# Every line must run, except on Redis 6, which lacks what some lines are
# for (sharded channels, functions): there every test must still pass.
case "$image" in
  redis:6*) binx test --coverage "$@" ;;
  *) binx test --coverage --min 100 "$@" ;;
esac

# The example program runs too, against the same server.
if [ "$#" -eq 0 ]; then
  echo "examples/visits.bx"
  out=$(cd examples && REDIS_URL="redis://:secret@127.0.0.1:56379/0" binx run visits.bx)
  echo "$out" | sed 's/^/  /'
  echo "$out" | tail -1 | grep -qx "done"
fi
