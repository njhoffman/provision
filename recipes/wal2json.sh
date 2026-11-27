#!/usr/bin/env bash
# wal2json: Postgres logical decoding output plugin (JSON), as used by
# Debezium's Postgres connector.
# https://github.com/eulerto/wal2json
# https://debezium.io/documentation/reference/stable/postgres-plugins.html
#
# postgresql.conf after installing:
#   shared_preload_libraries = 'wal2json'   # load the plugin at startup
#   wal_level = logical                     # logical decoding of the WAL
#   max_wal_senders = 4                     # processes streaming WAL changes
#   max_replication_slots = 4               # replication slots allowed
# A source-built postgres keeps it in its data directory (<datadir>/postgresql.conf);
# configure that build with --with-uuid=e2fs --with-libxml --with-openssl.

install() {
  src eulerto/wal2json
  make
  make install
}
