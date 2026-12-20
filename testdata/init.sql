-- The test database: users for each login method, and a table.
set password_encryption = 'md5';
create user md5_user password 'md5 secret';
set password_encryption = 'scram-sha-256';
create user scram_user password 'p@ss:w/rd é';
create user clear_user password 'clear secret';
create user trust_user;
create user tls_only password 'tls secret';
create database shop owner scram_user;
grant all on database shop to md5_user, clear_user, trust_user, tls_only;
grant all on schema public to md5_user, clear_user, trust_user, tls_only;

-- A standby streams from this server (test.sh), as this user.
create user replicator replication password 'replica secret';

-- Three databases, for shards.
create database shard_1 owner scram_user;
create database shard_2 owner scram_user;
create database shard_3 owner scram_user;

-- A user who can't ask whether a server is a standby.
create user limited_user password 'limited secret';
grant all on database shop to limited_user;
\connect shop
revoke execute on function pg_is_in_recovery() from public;
grant execute on function pg_is_in_recovery() to scram_user;
