# postgres

A PostgreSQL client for [BinX](https://github.com/binx-lang/compiler), written in BinX.

```sh
binx add github.com/binx-packages/postgres
```

```
import postgres

fn main() -> ! {
  let db = postgres.connect("postgres://binx:secret@localhost:5432/shop")

  for row in db.query("select name, population from cities where province = $1", ["QC"]) {
    print("{row.string("name") ?? "?"}: {row.int("population") ?? 0}")
  }

  db.close()
}
```

What it does, in short:

- **Every password login** PostgreSQL has (scram-sha-256, md5, password), and TLS with certificates always checked.
- **Queries** whose values can't become SQL (no SQL injection), **transactions** that can't be left open, **prepared statements** with binary results.
- **A pool** that many processes share, which replaces broken connections and never loses one.
- **COPY** in and out for millions of rows, **LISTEN/NOTIFY**, **time limits** and **cancelling**.
- **Failures with a kind** (`Conflict` for a duplicate, `Unauthorized` for a wrong password...), so a program reacts to the kind, not to the text.
- Tested against **PostgreSQL 14, 15, 16, 17 and 18**, with every line of the package run by the tests.

An example that uses most of it: [examples/cities.bx](examples/cities.bx).

## Contents

- [Connecting](#connecting)
- [Queries](#queries)
- [Rows](#rows)
- [Transactions](#transactions)
- [Prepared statements](#prepared-statements)
- [The pool](#the-pool)
- [Several servers: failover and standbys](#several-servers-failover-and-standbys)
- [Shards](#shards)
- [COPY](#copy)
- [LISTEN and NOTIFY](#listen-and-notify)
- [Time limits and cancelling](#time-limits-and-cancelling)
- [Failures](#failures)
- [Tracing](#tracing)
- [SQL injection](#sql-injection)
- [PostgreSQL versions](#postgresql-versions)
- [Tests](#tests)

## Connecting

`postgres.connect(url) -> postgres.Conn!` takes an address:

```
postgres://user:password@host:port/database?sslmode=require&connect_timeout=5
```

| Part | Default | Notes |
|---|---|---|
| `user` | required | |
| `password` | none | Escape special characters: `@` is `%40`, `:` is `%3A`, `/` is `%2F`. |
| `host` | `localhost` | A name, an IPv4 address, or an IPv6 one in brackets: `[::1]`. Several `host:port`, separated by commas, for [failover and standbys](#several-servers-failover-and-standbys). |
| `port` | `5432` | |
| `database` | the user's name | |

Settings after the `?`:

| Setting | Default | What it does |
|---|---|---|
| `sslmode` | `prefer` | `prefer`: TLS when the server offers it. `require`: TLS or nothing. `disable`: never. `verify-ca` and `verify-full` mean `require`. |
| `sslrootcert` | the system's | A PEM file of certificate authorities to trust instead, for a server with its own (most cloud databases give you one). |
| `connect_timeout` | none | Seconds to wait for the connection, as in `libpq`. |
| `timeout` | none | Milliseconds to wait for each answer; past it, the statement is cancelled. See [time limits](#time-limits-and-cancelling). |
| `statement_timeout` | the server's | Milliseconds the server lets a statement run (PostgreSQL's own setting). |
| `application_name` | none | The name the server shows for this connection, in `pg_stat_activity`. |
| `target_session_attrs` | `any` | Which of several servers will do: `any`, `read-write`, `read-only`, `primary`, `standby` or `prefer-standby`. See [several servers](#several-servers-failover-and-standbys). |
| `load_balance_hosts` | `disable` | `random`: try the servers in a random order, so connections spread over them. |
| `search_path` | none | The schemas table names are looked up in, like `app,public` (sent when connecting, as libpq's `options=-c search_path=...` and pgx's `search_path` do). |

A setting the package doesn't know is refused, with the list of the ones it knows, so a typo is never silently ignored.

**Certificates are always checked**, in every mode: name, dates and authority. With `prefer`, a server that offers TLS with a certificate that fails the check is refused, never silently used without encryption. (`libpq`'s `prefer` doesn't check certificates at all.)

**Logging in** works with every password method PostgreSQL has: `scram-sha-256` (the default since PostgreSQL 14: the password never crosses the network, and the server must prove it knows it too), `md5` (old servers) and `password`, plus `trust`. Kerberos, GSSAPI, SSPI and client certificates aren't supported yet.

| Function | Gives |
|---|---|
| `db.server_version()` | The server's version, as it says it: `"17.2"`, `"16.6 (Debian 16.6-1)"`. |
| `db.status()` | `"idle"`, `"transaction"` (inside one) or `"failed"` (inside one where a statement failed: only `rollback` works). |
| `db.close()` | Closes the connection. Using it afterwards fails with `Unavailable` ("the connection is closed"). |

## Queries

| Function | Gives |
|---|---|
| `db.query(sql, values) -> List[postgres.Row]!` | The rows of one statement. |
| `db.one(sql, values) -> postgres.Row!` | Its only row: `NotFound` when there's none, `Conflict` when there's more than one. |
| `db.exec(sql, values) -> Int!` | How many rows one statement inserted, updated or deleted. |
| `db.run(sql) -> Int!` | Runs SQL without values: one statement, or several separated by `;` (migrations). How many rows the last one changed. |

**Values** go in a list, matched to `$1`, `$2`... in the SQL. They're text, like PHP's PDO: write numbers as `"{n}"`, and `none` for NULL. PostgreSQL converts them to the column's type, and refuses what doesn't fit (`invalid input syntax for type integer: "abc"`).

```
db.exec("insert into users (name, age, city) values ($1, $2, $3)", ["Ana", "{age}", none])
```

Two helpers write the values that aren't plain text:

| Function | For |
|---|---|
| `postgres.bytea(bytes)` | A `bytea` column: `db.exec("insert into files values ($1)", [postgres.bytea(data)])`. |
| `postgres.array(items)` | An array: `db.query("select * from cities where id = any($1)", [postgres.array(["1", "2"])])`. `none` is NULL. |

## Rows

| Method | Gives | For |
|---|---|---|
| `row.string("name")` | `String?` | any column, as the server writes it |
| `row.int("id")` | `Int?` | `smallint`, `integer`, `bigint` |
| `row.float("score")` | `Float?` | `real`, `double precision` |
| `row.decimal("price")` | `Decimal?` | `numeric` and money: exact |
| `row.bool("active")` | `Bool?` | `boolean` |
| `row.bytes("photo")` | `Bytes?` | `bytea` |
| `row.timestamp("at")` | `time.Time?` | `timestamptz`, `timestamp` (read as UTC) and `date` |
| `row.list("tags")` | `List[String?]?` | a one-dimensional array: `{a,"b c",NULL}` gives `["a", "b c", none]` |
| `row.columns_of()` | `List[String]` | the column names, in order |

Each gives `none` for NULL. Asking for a column the row doesn't have, or reading `"abc"` as an Int, is a bug in the program, so it stops with what went wrong: `postgres: no column "nmae" in this row (its columns: id, name)`. The same goes for a date BinX can't hold (before 1677 or after 2262): read those with `row.string`.

## Transactions

`db.transaction` runs a function inside a transaction. It commits if the function succeeds, and rolls back if it fails, passing the failure up unchanged. A transaction written this way can't be left open by mistake.

```
db.transaction(fn(tx) -> ! {
  tx.exec("update accounts set cents = cents - $1 where id = $2", ["{amount}", "{from}"])
  tx.exec("update accounts set cents = cents + $1 where id = $2", ["{amount}", "{to}"])
})
```

| Function | Does |
|---|---|
| `db.transaction(work)` | As above. On a pool, the whole transaction runs on one borrowed connection. |
| `db.transaction_with(isolation, work)` | The same at an isolation level: `"read committed"` (the default), `"repeatable read"` or `"serializable"`. Under the last two, a transaction that clashes with another fails with `Conflict` (SQLSTATE 40001): run it again. |
| `db.begin()`, `db.commit()`, `db.rollback()` | The same by hand. |
| `db.savepoint(name)`, `db.rollback_to(name)`, `db.release_savepoint(name)` | A point inside a transaction to roll back to. |

## Prepared statements

`db.prepare(sql)` prepares a statement once on the server, to run many times with different values. It's faster for a statement that runs often, and its results come in binary where the package reads that type's binary form (numbers, booleans, `bytea`, `uuid`, dates and timestamps). Rows read the same either way.

```
let find = db.prepare("select name from users where id = $1")

for id in ids {
  print(find.fetch(["{id}"])[0].string("name") ?? "?")
}

find.release()
```

| Method | Gives |
|---|---|
| `statement.fetch(values)` | Its rows. |
| `statement.apply(values)` | How many rows it changed. |
| `statement.release()` | Frees it on the server. |

A statement belongs to the connection that prepared it. On a pool, take one connection with `acquire` first.

## The pool

`postgres.pool(url, size)` gives up to `size` connections, shared by every process. It's a `Conn` too, so the code is the same with or without one:

```
let db = postgres.pool(url, 10)

for request in requests {
  spawn handle(db, request)        // each process uses db as usual
}
```

- Each call (`query`, `exec`, `run`, `transaction`, `copy_in`...) borrows a connection and gives it back when done. A process waits while all of them are busy.
- A connection that comes back broken is closed and replaced. One left inside a transaction is rolled back. One held by a process that crashes is closed. No connection is ever lost.
- The first connection opens at once, so a wrong address or password fails at `pool(...)`. The others open when they're needed.
- `db.acquire()` takes one connection for yourself: for a prepared statement, a cancel, or several calls in a row on the same connection. `close()` gives it back.
- `db.close()` on the pool closes all of its connections. Processes still waiting for one get `Unavailable` ("the pool is closed").

Without a pool, a connection serves one process at a time: give each process its own, or use a pool.

## Several servers: failover and standbys

An address may name several servers, as libpq, pgx and tokio-postgres allow. The first that answers, and is of the kind asked for, is used:

```
// Writes: whichever server is the primary now (after a failover too).
let db = postgres.pool("postgres://app:secret@db-1:5432,db-2:5432/shop?target_session_attrs=read-write", 10)

// Reads: the standbys, spread over them; the primary if none answers.
let reads = postgres.pool("postgres://app:secret@db-1:5432,db-2:5432,db-3:5432/shop?target_session_attrs=prefer-standby&load_balance_hosts=random", 10)
```

| `target_session_attrs` | A server will do when |
|---|---|
| `any` | it answers |
| `read-write` | it accepts writes (`transaction_read_only` is off) |
| `read-only` | it doesn't |
| `primary` | it isn't a standby (`pg_is_in_recovery()` is false) |
| `standby` | it is one |
| `prefer-standby` | it is a standby; when none answers, any server |

Every new connection, including each one a pool opens, makes this choice again, so a pool follows a failover by itself. A standby can be a little behind its primary: send it only reads that can be. When no server will do, the connection fails with `Unavailable`, saying why the last one didn't.

## Shards

For data too large or too busy for one server, rows can be spread over several databases by a key (a customer, a tenant, a city), each database with its own pool:

```
let db = postgres.shards([
  "postgres://app:secret@db-1:5432/shop",
  "postgres://app:secret@db-2:5432/shop",
  "postgres://app:secret@db-3:5432/shop",
], 10)?

db.on(customer_id).exec("insert into orders (customer_id, total) values ($1, $2)", [customer_id, "42.50"])?

db.on(customer_id).transaction(fn(tx: postgres.Conn) -> ! {
  tx.exec("update customers set orders = orders + 1 where id = $1", [customer_id])?
  tx.exec("insert into orders (customer_id, total) values ($1, $2)", [customer_id, "42.50"])?
})?

for shard in db.all() {
  shard.run("create index if not exists orders_by_day on orders (day)")?   // migrations: on each
}
```

- `db.on(key)` is the pool of the database holding that key: everything about one key lives there, so transactions, joins and foreign keys on it work as on one server. Nothing spans two databases; a report over all of them runs `db.all()` one by one.
- A key's database comes from the key and the databases' names (`host:port/database`), by rendezvous hashing: every program with the same list finds the same database, whatever the list's order. `db.shard_of(key)` says which.
- **A database that is down is never replaced by another**: its keys fail with `Unavailable` until it's back. Writing them elsewhere would split one customer's rows over two databases.
- Adding a database moves about one key in n to it (and only to it): copy those rows over before switching to the new list, using `shard_of` on the new list to find them.
- Each address can name several servers (above), so each shard can have its own standbys and failover.

[Citus](https://www.citusdata.com/), a PostgreSQL extension, shards inside the database instead: to its clients it is one PostgreSQL server, with nothing to change in the program.

## COPY

COPY is PostgreSQL's fastest way to load or export many rows.

```
db.copy_in("copy cities (name, population) from stdin with (format csv)",
           ["Montreal,1762949\n", "Laval,438366\n"])
```

| Function | Does |
|---|---|
| `db.copy_in(sql, pieces) -> Int!` | Sends the pieces (usually lines of CSV ending in `\n`) to a `COPY ... FROM STDIN`. Gives how many rows went in. |
| `db.copy_in_from(sql, channel) -> Int!` | The same, reading the pieces from a channel until it's closed: for data too big to hold at once (another process reads a file and sends it). |
| `db.copy_out(sql) -> String!` | Everything a `COPY ... TO STDOUT` writes, as one String. |
| `db.copy_out_to(sql, channel) -> Int!` | The same, sending each piece (usually one row) to a channel as it arrives. Gives how many rows. |

## LISTEN and NOTIFY

```
let orders = postgres.listen(url, ["new_orders"])

for note in orders.notes {
  print("order {note.payload} (from server process {note.pid})")
}
```

- `postgres.listen(url, channels)` opens a connection of its own, owned by a new process. Each notification arrives on `listener.notes`, with its `channel`, `payload` and `pid`.
- The channel closes when the connection is lost, or after `listener.stop()`.
- `db.notify(channel, payload)` sends one. It's delivered when its transaction commits (at once outside one). The payload travels as a value, like any other.

## Time limits and cancelling

| | Does |
|---|---|
| `?connect_timeout=5` | Gives up connecting after 5 seconds. |
| `db.with_timeout(ms)` or `?timeout=ms` | Waits at most `ms` for each answer. Past it, the statement is cancelled on the server, and the call fails with `Unavailable` and `e.fields["timeout"]` set to `"yes"`. The connection stays usable. |
| `?statement_timeout=ms` | The server's own limit: it cancels the statement itself. |
| `db.cancel()` | From any process, stops the statement this connection is running: it fails with `Unavailable` (SQLSTATE 57014). Does nothing when none is running. |

If the server doesn't answer the cancel either (a network that went silent), the call fails with "no answer in time: close this connection", and `e.fields["broken"]` is `"yes"`. A pool replaces such a connection by itself.

## Failures

Every failure has a **kind** to react to, and a one-line message: PostgreSQL's text, its detail and hint, where in the SQL it happened, and the [SQLSTATE code](https://www.postgresql.org/docs/current/errcodes-appendix.html) in brackets.

```
postgres: duplicate key value violates unique constraint "people_email_key". Key (email)=(ana@example.com) already exists. [23505]
```

| Kind | When | SQLSTATE |
|---|---|---|
| `Conflict` | A duplicate, a missing reference, a transaction to run again | 23505, 23503, 40xxx |
| `Invalid` | A value the column refuses | 22xxx, other 23xxx |
| `Unauthorized` | Login refused | 28xxx |
| `Forbidden` | No permission | 42501 |
| `Unavailable` | Connection lost; server busy or shutting down; cancelled; too slow | 08xxx, 53xxx, 57xxx |
| `NotFound` | `one()` found no row | |
| `Failed` | Anything else (a syntax error, a missing table) | |

`e.fields` holds `"code"` (the SQLSTATE) and `"message"` (the server's message alone: `e.message` also has its detail and hint, which can quote the row's values), plus `"constraint"`, `"table"`, `"column"` and `"schema"` when the server names them:

```
fn sign_up(db: postgres.Conn, email: String, name: String) -> ! {
  db.exec("insert into people (email, name) values ($1, $2)", [email, name]) catch e {
    if (e.fields["constraint"] ?? "") == "people_email_key" {
      return Conflict("this email already has an account")
    }
    return e
  }
}
```

After a failed statement, the connection stays usable.

## Tracing

Every statement can be reported to a tracer: two functions, one called before it and one after, as Go's pgx calls a `Tracer`. The [observe](https://github.com/binx-packages/observe) package has such a pair, which turns each statement into an OpenTelemetry client span (in the request's trace) and a value of Prometheus's `db_client_operation_duration_seconds`:

```
import observe
import postgres

let db = postgres.pool(url, 10)?.traced(observe.db_start, observe.db_end)
```

- **What's traced:** `query`, `one`, `exec`, `execute`, `run`, prepared statements (`fetch`, `apply`) and `copy_in`, `copy_out`; on a connection, on a pool (a connection it lends keeps the tracer, and so does `acquire`), and in a transaction, where `BEGIN` and `COMMIT` are statements too. The pool's own checks and rollbacks aren't reported: they aren't yours.
- **What the tracer hears,** named as OpenTelemetry's database conventions name it: `db.system.name` (postgresql), `db.namespace` (the database), `db.operation.name` (the SQL's first word: SELECT, INSERT, COPY), `db.query.text`, `server.address` and `server.port`; then `db.response.returned_rows`, or for a failure `error.type` and `db.response.status_code` (the SQLSTATE, like `23505`) and the server's message, without its detail: "duplicate key value violates unique constraint", never "Key (email)=(ana@example.com) already exists".
- **Values are never sent:** `db.query.text` is the SQL with `$1`, `$2`. A value given as a parameter stays out of every trace, which is one more reason to [always use parameters](#sql-injection). `run` takes no parameters, so its SQL is sent as written: keep secrets out of SQL passed to `run`.
- **Your own tracer:** any two functions with these types work, `fn(List[String]) -> String` and `fn(String, List[String])`: the attributes come in pairs, and what the first gives back (a token) is handed to the second.
- **Without a tracer,** a statement only checks that its connection has none.

## SQL injection

**Values can't change a query.** They travel separately from the SQL (PostgreSQL's extended protocol), so whatever a value contains, it's only ever a value: `x'; drop table users; --` is stored as that text. Always pass values as `$1`, `$2`...

**SQL built from text is still yours to get right.** This is unsafe, as in any language:

```
db.query("select * from users where name = '{name}'", [])      // don't
db.query("select * from users where name = $1", [name])        // do
```

Names (tables, columns) can't be `$1` values in SQL. When a name comes from outside, quote it with `postgres.identifier(name)`, which doubles any quote inside so it can't end the name early:

```
db.run("create table {postgres.identifier(table)} (id int)")
```

**And the compiler checks it.** The SQL of every function here takes only text your program wrote itself, so this doesn't build:

```
db.query("select * from users where email = '{email}'", [])
error: this has text that the program didn't write, and `Conn.query` reads it as SQL
```

A query can still be put together from pieces, as long as each piece is yours: literals, constants, numbers, and `postgres.identifier(name)`, which quotes a name. A function of yours that takes a piece of SQL says so with `@sql(name)` above it. See [Text that is code](https://binx-lang.org/docs/attributes#text-that-is-code).

## PostgreSQL versions

The package speaks version 3.0 of PostgreSQL's protocol. Every server since PostgreSQL 7.4 (2003) speaks it, and new versions add messages without changing the old ones. To keep working with versions that don't exist yet, the package:

- skips messages it doesn't know, and the notices and setting changes a server may send at any time;
- reads each column by its type, and falls back to text for a type it has no binary reader for;
- asks only for version 3.0, so a newer server that offers more just agrees to 3.0.

Its tests run against PostgreSQL 14, 15, 16, 17 and 18 on every change, and once a week even when nothing changed. A new PostgreSQL release that breaks something shows up there before it reaches you.

## Tests

```sh
./test.sh                 # PostgreSQL 17
PG_VERSION=15 ./test.sh   # another version
./test.sh --all           # 14 to 18, one after the other
```

`test.sh` starts PostgreSQL in Docker with TLS (the compiler's test certificates in `testdata/`) and one user per login method, plus a standby streaming from it (for `target_session_attrs`) and three databases for shards, runs every test with coverage, then runs [examples/cities.bx](examples/cities.bx). Less than 100% of the package's lines run is a failure.

The tests cover every login method, wrong passwords, TLS refused and accepted, values, NULLs, every type, server errors and their kinds, transactions and savepoints, prepared statements, COPY both ways, notifications, cancelling and time limits, and a pool shared by 20 processes with connections killed under it. Pretend servers misbehave on purpose: one that can't prove it knows the password, malformed messages, connections dropped halfway, a server that never answers.

## License

Apache License, Version 2.0: see [LICENSE](LICENSE) and [NOTICE](NOTICE).
