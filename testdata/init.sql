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
