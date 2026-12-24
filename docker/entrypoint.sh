#!/usr/bin/env bash
set -euo pipefail

PORT="${PORT:-10000}"
USE_EMBEDDED_DB="${USE_EMBEDDED_DB:-true}"
DB_NAME="${DB_NAME:-soet_college}"

echo "[SOET] Configuring Apache to listen on port ${PORT}..."
sed -ri "s/^Listen [0-9]+/Listen ${PORT}/" /etc/apache2/ports.conf
sed -ri "s/<VirtualHost \*:[0-9]+>/<VirtualHost *:${PORT}>/" /etc/apache2/sites-available/000-default.conf

# Ensure upload dirs are writable on every boot (handles fresh mounted volumes)
mkdir -p /var/www/html/uploads
chown -R www-data:www-data /var/www/html/uploads

if [ "${USE_EMBEDDED_DB}" = "true" ]; then
    echo "[SOET] Starting embedded MariaDB (loopback 127.0.0.1:3306)..."
    mkdir -p /run/mysqld /var/lib/mysql
    chown -R mysql:mysql /run/mysqld /var/lib/mysql

    if [ ! -d /var/lib/mysql/mysql ]; then
        echo "[SOET] Initializing MariaDB system tables..."
        if command -v mariadb-install-db >/dev/null 2>&1; then
            mariadb-install-db --user=mysql --datadir=/var/lib/mysql >/dev/null
        else
            mysql_install_db --user=mysql --datadir=/var/lib/mysql >/dev/null
        fi
    fi

    MARIADBD_BIN="$(command -v mariadbd || command -v mysqld)"
    MARIADB_BIN="$(command -v mariadb || command -v mysql)"
    MARIADB_ADMIN_BIN="$(command -v mariadb-admin || command -v mysqladmin)"

    "${MARIADBD_BIN}" \
        --user=mysql \
        --datadir=/var/lib/mysql \
        --socket=/run/mysqld/mysqld.sock \
        --pid-file=/run/mysqld/mysqld.pid \
        --bind-address=127.0.0.1 \
        --port=3306 \
        --skip-networking=0 \
        --character-set-server=utf8mb4 \
        --collation-server=utf8mb4_unicode_ci \
        --innodb-buffer-pool-size=32M \
        --key-buffer-size=8M \
        --max-connections=30 \
        --max-allowed-packet=16M \
        --performance-schema=OFF \
        >/dev/stderr 2>&1 &

    echo "[SOET] Waiting for MariaDB to accept connections..."
    DB_READY=0
    for i in $(seq 1 60); do
        if "${MARIADB_ADMIN_BIN}" --socket=/run/mysqld/mysqld.sock ping --silent >/dev/null 2>&1; then
            DB_READY=1
            break
        fi
        sleep 0.5
    done

    if [ "${DB_READY}" -ne 1 ]; then
        echo "[SOET] ERROR: MariaDB failed to start within 30 seconds." >&2
        exit 1
    fi

    # Enable TCP loopback root login compatible with PHP PDO (mysql_native_password)
    "${MARIADB_BIN}" --socket=/run/mysqld/mysqld.sock -u root <<'SQL'
ALTER USER 'root'@'localhost' IDENTIFIED VIA mysql_native_password USING PASSWORD('');
CREATE USER IF NOT EXISTS 'root'@'127.0.0.1' IDENTIFIED VIA mysql_native_password USING PASSWORD('');
ALTER USER 'root'@'127.0.0.1' IDENTIFIED VIA mysql_native_password USING PASSWORD('');
GRANT ALL PRIVILEGES ON *.* TO 'root'@'127.0.0.1' WITH GRANT OPTION;
FLUSH PRIVILEGES;
SQL

    # Create database and import schema.sql once (idempotent on restarts)
    "${MARIADB_BIN}" --socket=/run/mysqld/mysqld.sock -u root -e \
        "CREATE DATABASE IF NOT EXISTS \`${DB_NAME}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"

    TABLE_EXISTS="$("${MARIADB_BIN}" --socket=/run/mysqld/mysqld.sock -u root -Nse \
        "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='${DB_NAME}' AND table_name='documents';")"

    if [ "${TABLE_EXISTS:-0}" -eq 0 ] && [ -f /var/www/html/database/schema.sql ]; then
        echo "[SOET] Importing database/schema.sql into ${DB_NAME}..."
        "${MARIADB_BIN}" --socket=/run/mysqld/mysqld.sock -u root \
            --default-character-set=utf8mb4 "${DB_NAME}" < /var/www/html/database/schema.sql
        echo "[SOET] Database import completed."
    else
        echo "[SOET] Database ${DB_NAME} already initialized."
    fi
else
    echo "[SOET] USE_EMBEDDED_DB=${USE_EMBEDDED_DB}; using external DB at ${DB_HOST:-}:${DB_PORT:-3306}."
fi

echo "[SOET] Starting Apache foreground server..."
exec apache2-foreground
