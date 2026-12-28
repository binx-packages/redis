# redis

A Redis client for [BinX](https://github.com/binx-lang/compiler), written in BinX. It also works with Valkey.

```sh
binx add github.com/binx-packages/redis
```

```
import redis

fn main() -> ! {
  let r = redis.connect("redis://:secret@localhost:6379/0")?

  r.set("city", "Montreal")?
  r.incr("visits", 1)?
  print(r.get("city")? ?? "nobody")

  r.close()
}
```

What it does, in short:

- **RESP3**, with RESP2 for older servers; ACL users, passwords, databases and **TLS**, with certificates always checked.
- **Every Redis command** through `do`, and typed helpers for strings, hashes, lists, sets, sorted sets and streams.
- **Pipelines**, **transactions** (`multi`, and `watch` for optimistic locking), **scripts** by SHA-1 and **functions**.
- **Streams** with consumer groups, **pub/sub** that reconnects by itself, a **pool** that many processes share.
- **Sentinel** (it follows failovers) and **Cluster** (it follows slots as they move).
- **Time limits**, and **failures with a kind** (`Unauthorized` for a wrong password, `Forbidden` for an ACL refusal...), so a program reacts to the kind, not to the text.
- **Tracing** that fits the [observe](https://github.com/binx-packages/observe) package.
- Tested against **Redis 6.2, 7.2, 7.4 and 8, and Valkey 8**, with every line of the package run by the tests.

An example that uses most of it: [examples/visits.bx](examples/visits.bx).

## Contents

- [Connecting](#connecting)
- [Commands](#commands)
- [Replies](#replies)
- [Pipelines](#pipelines)
- [Transactions](#transactions)
- [Scripts and functions](#scripts-and-functions)
- [Streams](#streams)
- [Pub/sub](#pubsub)
- [The pool](#the-pool)
- [Sentinel](#sentinel)
- [Cluster](#cluster)
- [Ring](#ring)
- [Client-side caching](#client-side-caching)
- [Time limits](#time-limits)
- [Failures](#failures)
- [Tracing](#tracing)
- [Compared with go-redis and redis-rs](#compared-with-go-redis-and-redis-rs)
- [Redis versions](#redis-versions)
- [Tests](#tests)
- [License](#license)

## Connecting

```
let r = redis.connect("redis://localhost:6379")?                        // no password
let r = redis.connect("redis://:secret@cache.montreal.local:6379/2")?   // a password, database 2
let r = redis.connect("redis://app:secret@cache.montreal.local/0")?     // an ACL user
let r = redis.connect("rediss://:secret@cache.montreal.local:6380?ca_file=ca.pem")?   // TLS
```

`redis://` is a plain connection, `rediss://` TLS. With TLS, the server's certificate is always checked: against the system's certificate authorities, or the ones in `ca_file`. A password with `@`, `:` or `/` in it is written with `%` escapes (`p%40ss` for `p@ss`).

Settings go after `?`, joined by `&`:

| Setting | What it does | Default |
|---|---|---|
| `timeout` | Longest wait for each answer, in milliseconds (0: no limit). Blocking commands (BLPOP...) get their own wait on top. | 0 |
| `connect_timeout` | Longest wait to connect and log in, in milliseconds. | 10000 |
| `client_name` | The name `CLIENT LIST` shows. | `binx` |
| `protocol` | `3` (RESP3) or `2` (RESP2). A server older than Redis 6 is spoken to in RESP2 by itself. | 3 |
| `db` | The database, as `/2` does. | 0 |
| `ca_file` | The certificate authorities to trust (PEM), for TLS. | the system's |
| `cert`, `key` | A client certificate and its key (PEM), for servers that ask for one. | none |
| `sentinel_user`, `sentinel_password` | The login for the sentinels (see [Sentinel](#sentinel)). | none |
| `read_from_replicas` | `yes`: in a cluster, reads go to replicas (see [Cluster](#cluster)). | `no` |

`r.close()` closes the connection. Closing twice does nothing.

## Commands

Any command, each argument apart:

```
r.do(["HSET", "user:42", "city", "Laval", "visits", "3"])?
let reply = r.do(["OBJECT", "ENCODING", "user:42"])?
```

`do_bytes` takes `Bytes` arguments, for binary values. A few commands change the connection itself, which may be shared (a pool's), so `do` refuses them and says what to use instead: `SELECT` (the database goes in the address), `MULTI`, `EXEC`, `DISCARD`, `WATCH`, `UNWATCH` (use `multi` and `watch`), `SUBSCRIBE` and its kind (use `redis.subscribe`), `MONITOR`, `HELLO`, `RESET`, `QUIT`.

Typed helpers, for the commands used most:

| Kind | Methods |
|---|---|
| Keys | `delete`, `unlink`, `exists`, `expire`, `persist`, `ttl`, `kind`, `rename`, `scan` |
| Strings | `get`, `get_bytes`, `set`, `set_bytes`, `set_for` (with a lifetime), `set_new` (only if new: a lock), `swap`, `get_many`, `set_many`, `incr`, `incr_float`, `append` |
| Hashes | `hset`, `hget`, `hgetall`, `hdel`, `hincr`, `hexists`, `hlen`, `hscan` |
| Lists | `lpush`, `rpush`, `lpop`, `rpop`, `lrange`, `llen`, `ltrim`, `lrem`, `blpop`, `brpop`, `lmove`, `blmove` |
| Sets | `sadd`, `srem`, `smembers`, `sismember`, `scard`, `sinter`, `sunion` |
| Geo | `geoadd`, `geopos`, `geodist`, `geosearch` (around a place), `geosearch_from` (around a member) |
| HyperLogLog | `pfadd`, `pfcount`, `pfmerge` |
| Bits | `setbit`, `getbit`, `bitcount`, `bitpos`, `bitop` |
| Sorted sets | `zadd`, `zscore`, `zincr`, `zrange`, `zrevrange`, `zrange_by_score`, `zrank`, `zrem`, `zcard`, `zcount`, `zpopmin`, `zpopmax`, `bzpopmin` |
| Streams | see [Streams](#streams) |
| The server | `ping`, `publish`, `spublish`, `dbsize`, `flushdb`, `info` |

A value that may not be there is an optional: `r.get("city")?` is a `String?`, `none` when the key doesn't exist. Times are in milliseconds everywhere (`set_for`, `expire`, `ttl`, `blpop`...), as in the rest of BinX.

## Replies

`do` gives a `Reply`, which holds what the server sent, RESP3's kinds included:

```
let reply = r.do(["HGETALL", "user:42"])?
let fields = reply.string_map()          // {"city": "Laval", "visits": "3"}
```

| Method | Gives |
|---|---|
| `text()` | `String?`: a string, a status, a number or a boolean as text |
| `bytes()` | `Bytes?` |
| `int()`, `float()`, `bool()` | the number, or whether it's true (`1`, `#t`) |
| `list()`, `strings()` | the items of an array, a set or a push |
| `map()`, `string_map()` | a map's entries (RESP3), or an array of pairs (RESP2) |
| `is_nil()` | no value (a missing key) |

## Pipelines

Commands sent together, in one round trip, each with its own result:

```
let out = r.pipeline()
  .add(["INCR", "visits"])
  .add(["EXPIRE", "visits", "60"])
  .run()?
```

`run` fails only if the connection does; a command the server refuses is that command's own failure in the list.

## Transactions

`multi` runs commands as one transaction: no other client's command runs between them.

```
r.multi([["DECRBY", "account:1", "30"], ["INCRBY", "account:2", "30"]])?
```

A command can still fail on its own while the others run (as in Redis itself); a command refused before anything runs (a wrong number of arguments) fails the whole transaction with `Conflict`, and nothing runs.

`watch` is optimistic locking: it watches keys, lets a function read them and say what to write, then writes it only if no watched key changed meanwhile. When one did, nothing is written and the call fails with `Conflict` (`e.fields["watch"]` is `"yes"`): call it again to retry with fresh values.

```
r.watch(["stock:42"], fn(c: redis.Conn) -> List[List[String]]! {
  let left = (c.get("stock:42")? ?? "0").to_int() ?? 0
  if left < 1 {
    return Conflict("sold out")
  }
  [["DECR", "stock:42"], ["RPUSH", "orders", "42"]]
})?
```

## Scripts and functions

```
let next = redis.script("return redis.call('INCRBY', KEYS[1], ARGV[1])")
let n = r.eval(next, ["visits"], ["5"])?.int() ?? 0
```

A script is sent by its SHA-1 (EVALSHA), and in full only the first time a server doesn't know it. `r.load(script)` loads it beforehand. `r.fcall(name, keys, args)` calls a function from a library loaded with `FUNCTION LOAD` (Redis 7).

## Streams

```
let id = r.xadd("orders", "*", {"city": "Montreal", "total": "12.50"}, 10000)?   // keeps about 10000 entries

r.xgroup_create("orders", "billing", "0")?
for e in r.xreadgroup("orders", "billing", "worker-1", ">", 10, 5000)? {
  print("{e.id}: {e.fields["total"] ?? "?"}")
  r.xack("orders", "billing", [e.id])?
}
```

Also `xlen`, `xrange`, `xread`, `xdel`, `xtrim`, `xpending`, `xautoclaim` (take over what another consumer left waiting) and `xclaim`. A wait of `-1` ms waits for ever; `0` doesn't wait.

## Pub/sub

```
let sub = redis.subscribe("redis://localhost:6379", ["news", "orders:*"])?
while true {
  let m = sub.receive()?
  print("{m.channel}: {m.payload}")
}
```

A name with `*`, `?` or `[` is a pattern (PSUBSCRIBE); `m.pattern` says which one matched. `r.subscribe(channels)` does the same with a connection's address, so a pool, a cluster or a ring can be asked too. `receive_within(ms)` waits at most that long. `listen` and `stop_listening` change the channels; `close` ends it. When the connection drops, the subscriber connects again by itself (waiting longer between tries, up to 2 s) and listens to the same channels; messages published meanwhile are lost, as with any Redis subscriber.

## The pool

One connection serves one command at a time. A pool keeps several, shared by every process of the program:

```
let r = redis.pool("redis://:secret@localhost:6379", 10)?
spawn worker(r)   // each process uses r as a connection
```

A command takes a connection, uses it and gives it back. A broken connection (no answer in time, the server gone) is replaced; one held by a process that crashes is closed, never lost. `watch` holds one connection for the whole of its function. `close` closes them all.

## Sentinel

```
let r = redis.sentinel(["sentinel-1:26379", "sentinel-2:26379"], "shop", "redis://:secret@/0")?
let p = redis.sentinel_pool(["sentinel-1:26379", "sentinel-2:26379"], "shop", "redis://:secret@/0", 10)?
```

The sentinels say which server is the master; the driver checks it is one (`ROLE`), and asks again on every new connection, so a pool follows a failover. A write that reaches a replica (`READONLY`, right after a failover) fails with `Unavailable` and that connection is replaced. `sentinel_password=` in the address logs in to the sentinels themselves.

## Cluster

```
let r = redis.cluster(["redis://:secret@10.0.0.1:6379", "redis://:secret@10.0.0.2:6379"], 10)?
r.set("user:42", "Ana")?
```

One or a few nodes are enough to start; the cluster says where the rest are. Each command goes to the master holding its key's hash slot, with a pool of `size` connections per node. The driver follows the cluster when slots move: a `MOVED` answer updates its map (and reads the whole map again, at most twice a second), an `ASK` answer sends that one command to the node named, and `TRYAGAIN` (a slot halfway through moving) waits a little and tries again.

- A **pipeline** is split between the nodes, and its replies come back in the order of its commands.
- A **transaction**, `watch` and a **script** run on one node, so their keys must share a hash slot. A tag in braces makes keys share one: `cart:{42}:items` and `cart:{42}:total` both hash `42`. Keys in different slots get the server's `CROSSSLOT` error.
- `scan`, `dbsize`, `flushdb` and `load` cover every master; `r.masters()` gives a connection to each, for anything else.
- Commands without a key (`PING`, `INFO`, `PUBLISH`) go to one master. `r.subscribe(channels)` listens through one node: the cluster passes every message on.
- **Sharded channels** (Redis 7): `r.spublish(channel, message)` and `r.subscribe_sharded(channels)`. Each channel lives on the node holding its slot, so messages don't cross the whole cluster. The subscriber listens on each node needed, and follows a channel when its slot moves or its node goes away.
- **Reads from replicas**: with `?read_from_replicas=yes`, commands that only read go to the replicas of the key's master, taking turns, and to the master when it has none (or one refuses). A replica may be a moment behind its master: use it for reads that can be.

## Ring

Keys spread over Redis servers that know nothing of each other, for caches (go-redis's Ring):

```
let r = redis.ring(["redis://:secret@cache-1:6379", "redis://:secret@cache-2:6379"], 10)?
```

Each key goes to a server chosen from its hash slot and the servers' names (`host:port/db`), so every client of the same servers puts it on the same one. A heartbeat pings each server twice a second: after three missed answers its keys go to the others, until it answers again. What it held is out of reach meanwhile: a ring is for data that can be lost, like a cache.

As in a cluster, keys of one command, transaction, `watch` or script must share a slot (`{tag}`), or the call fails with `Invalid` and the code `CROSSSLOT` before anything is sent. `PUBLISH` goes to the server of its channel, and `r.subscribe` follows each channel there; a pattern can't be followed across servers.

## Client-side caching

Reads answered from the program's memory, kept right by Redis (6 and up):

```
let r = redis.cached("redis://:secret@localhost:6379", 10, 10_000)?   // a pool of 10, up to 10,000 answers
r.get("city:42")?     // asks Redis
r.get("city:42")?     // from memory, until city:42 changes
let st = r.cache_stats()   // hits, misses and answers held (none without a cache)
```

Redis tells the cache which keys changed (`CLIENT TRACKING`), on a connection of its own, and their answers are dropped before anyone reads them again. An answer read while one of its keys changed is never kept. Past `max_keys` answers, the oldest go. If the connection hearing changes drops, every answer is dropped and the cache starts again with new connections, trying at most once a second.

Only single commands that read keys are kept (`GET`, `HGETALL`, `LRANGE`, `ZRANGE`...). Writes, pipelines, transactions, server errors and reads whose answer changes by itself (`TTL`, `SRANDMEMBER`) always go to Redis.

## Time limits

`?timeout=2000` in the address, or `r.with_timeout(2000)` for a copy of a connection with its own limit. A blocking command (BLPOP, XREAD with a wait...) gets its own wait on top. The limit covers sending the command too, so a frozen server can't hold up a big value. Past the limit, the call fails with `Unavailable` (`e.fields["timeout"]` is `"yes"`) and **the connection is closed**: an answer still on its way must never be taken for the next command's. A pool replaces it; a connection of your own must be opened again.

## Failures

Every failure says what kind it is, and a server error keeps its code in `e.fields["code"]`:

| Kind | When |
|---|---|
| `Unauthorized` | A wrong password or user (`WRONGPASS`, `NOAUTH`) |
| `Forbidden` | The ACL doesn't allow it (`NOPERM`) |
| `NotFound` | A missing script (`NOSCRIPT`) or group (`NOGROUP`), renaming a key that doesn't exist |
| `Conflict` | A watched key changed, a transaction refused (`EXECABORT`), a group that exists (`BUSYGROUP`) |
| `Unavailable` | The server can't be reached, didn't answer in time, is loading, busy, out of memory, read-only (a replica), or a cluster slot is moving or down |
| `Invalid` | Anything else the server refused: a wrong type (`WRONGTYPE`), a bad argument, `CROSSSLOT` |

```
match r.get("city") {
  ok(v) -> print(v ?? "nobody")
  err(e) -> match e.kind {
    Unavailable -> print("Redis is down, using the database")
    _ -> print(e.message)
  }
}
```

## Tracing

```
import observe

let r = redis.connect(url)?.traced(observe.db_start, observe.db_end)
```

Each command (a pipeline or a transaction counts as one) is reported with OpenTelemetry's names: `db.system.name` (`redis`), `db.namespace` (the database), `db.operation.name` (`GET`, `PIPELINE`, `MULTI`), `server.address` and `server.port`, and after a failure `error.type` (the server's code, or `timeout` or `unavailable`). Values and keys are never sent.

## Compared with go-redis and redis-rs

| | redis (BinX) | go-redis | redis-rs |
|---|---|---|---|
| RESP3, RESP2 for old servers | ✅ | ✅ | ✅ |
| TLS, client certificates, ACL users | ✅ | ✅ | ✅ |
| Any command, typed helpers | ✅ | ✅ | ✅ |
| Pipelines, transactions, WATCH | ✅ | ✅ | ✅ |
| Scripts by SHA-1, functions | ✅ | ✅ | ✅ |
| Streams and consumer groups | ✅ | ✅ | ✅ |
| Pub/sub, patterns, reconnecting | ✅ | ✅ | ✅ |
| A pool shared by every task | ✅ | ✅ | ✅ (with r2d2/bb8/deadpool) |
| Sentinel | ✅ | ✅ | ✅ |
| Cluster: slots, MOVED, ASK, pipelines across nodes | ✅ | ✅ | ✅ |
| OpenTelemetry tracing | ✅ | ✅ (a separate module) | ❌ |
| Failures with a kind | ✅ | ❌ (one error type) | ✅ (ErrorKind) |
| A late answer can never reach the next command | ✅ (the connection is closed) | ✅ | ✅ |
| Sharded pub/sub (SSUBSCRIBE), following slots that move | ✅ | ✅ | ✅ |
| Client-side caching (CLIENT TRACKING) | ✅ | ✅ | ✅ |
| Typed helpers for geo, HyperLogLog, bitmaps | ✅ | ✅ | ✅ |
| Reading from replicas in a cluster | ✅ | ✅ | ✅ |
| Ring (sharding without a cluster) | ✅ | ✅ | ❌ |
| Keys in different slots refused before sending | ✅ | ❌ (the server refuses) | ❌ (the server refuses) |

## Redis versions

Tested against Redis 6.2, 7.2, 7.4 and 8, and Valkey 8: the oldest Redis still in wide use to the newest. Redis 5 and older are spoken to in RESP2, without ACL users. Functions (`fcall`) need Redis 7.

## Tests

```sh
./test.sh            # Redis 7.4 in Docker, every test, coverage must be 100%
./test.sh --all      # every supported version, one after the other
KEEP=1 ./test.sh     # leaves the servers running, to run one file: binx test tests/ring_test.bx
```

Every line of the package must run in the tests, on every version but Redis 6.2: it has no sharded channels or functions, so the lines for them can't run there; every test must still pass on it.

`test.sh` starts a Redis with TLS and test users, a Sentinel and a six-node Cluster (three masters, three replicas), all on 127.0.0.1, runs `binx test --coverage --min 100`, then the example. Pretend servers in `tests/odd_test.bx` play what a real Redis rarely or never does (cut replies, unknown bytes, a server going away, a cluster answering oddly): each must end in a clear answer or a clear error.

## License

[Apache License, Version 2.0](LICENSE).
