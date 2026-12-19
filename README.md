# postgres

A PostgreSQL client for [BinX](https://github.com/binx-lang/compiler), written in BinX.

```sh
binx add github.com/binx-packages/postgres
```

```
import postgres

fn main() {
  match report("postgres://binx:secret@localhost:5432/shop") {
    err(e) -> print(e.message)
    ok -> {}
  }
}

fn report(url: String) -> ! {
  let db = postgres.connect(url)?
  let rows = db.query("select name, population from cities where province = $1", ["QC"])?
  for row in rows {
    print("{row.string("name") ?? "?"}: {row.int("population") ?? 0}")
  }
  db.close()
}
```

## Connecting

`postgres.connect(url) -> postgres.Conn!` takes an address:

```
postgres://user:password@host:port/database?sslmode=require&sslrootcert=ca.pem
```

| Part | Default | Notes |
|---|---|---|
| `user` | required | |
| `password` | none | Escape special characters: `@` is `%40`, `:` is `%3A`, `/` is `%2F`. |
| `host` | `localhost` | A name, an IPv4 address, or an IPv6 one in brackets: `[::1]`. |
| `port` | `5432` | |
| `database` | the user's name | |
| `sslmode` | `prefer` | `prefer`: TLS when the server offers it. `require`: TLS or nothing. `disable`: never. `verify-ca` and `verify-full` mean `require`. |
| `sslrootcert` | the system's | A PEM file of certificate authorities to trust instead, for a server with its own (most cloud databases give you one). |

**Certificates are always checked**, in every mode: name, dates and authority. With `prefer`, a server that offers TLS with a certificate that fails the check is refused, never silently used without encryption. (`libpq`'s `prefer` doesn't check certificates at all.)

**Logging in** works with every password method PostgreSQL has: `scram-sha-256` (the default since PostgreSQL 14: the password never crosses the network, and the server must prove it knows it too), `md5` (old servers) and `password`, plus `trust`. Kerberos, GSSAPI, SSPI and client certificates aren't supported yet.

## Queries

| Function | Gives |
|---|---|
| `db.query(sql, values) -> List[postgres.Row]!` | The rows of one statement. |
| `db.exec(sql, values) -> Int!` | How many rows one statement inserted, updated or deleted. |
| `db.run(sql) -> Int!` | Runs SQL without values: one statement or several separated by `;` (migrations, `begin`, `commit`). How many rows the last one changed. |
| `db.close()` | Closes the connection. Using it afterwards gives "the connection is closed". |

**Values** go in a list, matched to `$1`, `$2`, ... in the SQL. They're text, like PHP's PDO: write numbers with `"{n}"`, and `none` for NULL. PostgreSQL converts them to the column's type, and refuses what doesn't fit (`invalid input syntax for type integer: "abc"`).

```
db.exec("insert into users (name, age, city) values ($1, $2, $3)", ["Ana", "{age}", none])?
```

**No SQL injection.** Values travel separately from the SQL (PostgreSQL's extended protocol), so whatever a value contains, it's only ever a value: `x'; drop table users; --` is stored as that text.

**Transactions** are plain SQL: `db.run("begin")?`, then your statements, then `db.run("commit")?` (or `"rollback"`).

## Rows

| Method | Gives |
|---|---|
| `row.string("name")` | `String?` |
| `row.int("id")` | `Int?` |
| `row.float("score")` | `Float?` |
| `row.decimal("price")` | `Decimal?`: exact, for `numeric` and money |
| `row.bool("active")` | `Bool?` |
| `row.columns_of()` | `List[String]`: the column names, in order |

Each gives `none` for NULL. Asking for a column the row doesn't have, or reading `"abc"` as an Int, is a bug in the program: it stops with what went wrong (`postgres: no column "nmae" in this row (its columns: id, name)`).

## Errors

Every error is one line: PostgreSQL's message, its detail and hint, where in the SQL it happened, and the [SQLSTATE code](https://www.postgresql.org/docs/current/errcodes-appendix.html) in brackets.

```
postgres: duplicate key value violates unique constraint "people_email_key". Key (email)=(ana@example.com) already exists. [23505]
postgres: syntax error at or near "selec" (at character 1 of the SQL) [42601]
postgres: password authentication failed for user "shop" [28P01]
```

To react to one kind, check the code: `e.message.ends_with("[23505]")` is a duplicate. The connection stays usable after an error in a statement.

## Processes

A connection belongs to one process at a time: give each process its own, or send work to one process that owns it. Connection pools are next.

## Tests

```sh
./test.sh
```

starts PostgreSQL 17 in Docker with TLS (the compiler's test certificates in `testdata/`) and one user per login method, then runs the tests with coverage. They cover every login method, wrong passwords, TLS refused and accepted, values, NULLs, types, server errors, a 20,000-row result, and pretend servers that misbehave (a server that can't prove it knows the password, malformed messages, connections dropped halfway). Every line of the package runs (100%).

## Not yet

Connection pools, `LISTEN`/`NOTIFY`, `COPY`, binary results, prepared statements kept between calls, and typed rows checked by the compiler (`db.query[User](...)`, on the [roadmap](https://github.com/binx-lang/compiler/blob/main/docs/roadmap.md)).

## License

Apache License, Version 2.0: see [LICENSE](LICENSE) and [NOTICE](NOTICE).
