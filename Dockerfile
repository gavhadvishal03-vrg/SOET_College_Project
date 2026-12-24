FROM php:8.2-apache

# Install system dependencies, MariaDB (for self-contained demo mode), and PHP extension deps
RUN apt-get update && apt-get install -y --no-install-recommends \
        mariadb-server \
        mariadb-client \
        libzip-dev \
        libonig-dev \
        libpng-dev \
        libjpeg-dev \
        libwebp-dev \
        libfreetype6-dev \
    && docker-php-ext-configure gd --with-freetype --with-jpeg --with-webp \
    && docker-php-ext-install -j"$(nproc)" pdo_mysql mysqli mbstring zip gd \
    && a2enmod rewrite headers \
    && rm -rf /var/lib/apt/lists/*

# Production PHP configuration matching SOET upload limits and safe error logging
RUN { \
        echo 'upload_max_filesize = 40M'; \
        echo 'post_max_size = 45M'; \
        echo 'memory_limit = 128M'; \
        echo 'max_execution_time = 60'; \
        echo 'display_errors = Off'; \
        echo 'log_errors = On'; \
        echo 'error_log = /dev/stderr'; \
        echo 'date.timezone = Asia/Kolkata'; \
    } > /usr/local/etc/php/conf.d/soet.ini

# Allow .htaccess overrides and suppress Apache FQDN warning; tune prefork for 512MB RAM
RUN { \
        echo 'ServerName localhost'; \
        echo '<Directory /var/www/html>'; \
        echo '    AllowOverride All'; \
        echo '    Require all granted'; \
        echo '</Directory>'; \
        echo '<IfModule mpm_prefork_module>'; \
        echo '    StartServers 2'; \
        echo '    MinSpareServers 2'; \
        echo '    MaxSpareServers 4'; \
        echo '    MaxRequestWorkers 12'; \
        echo '    MaxConnectionsPerChild 200'; \
        echo '</IfModule>'; \
    } > /etc/apache2/conf-available/soet.conf \
    && a2enconf soet

WORKDIR /var/www/html
COPY . /var/www/html

# Ensure all required upload directories exist and are writable by Apache
RUN mkdir -p \
        uploads/admissions uploads/blogs uploads/courses uploads/departments \
        uploads/documents uploads/events uploads/facilities uploads/faculty \
        uploads/gallery uploads/logos uploads/news uploads/notices \
        uploads/placements uploads/settings uploads/students \
    && chown -R www-data:www-data /var/www/html/uploads \
    && chmod -R 775 /var/www/html/uploads

COPY docker/entrypoint.sh /usr/local/bin/entrypoint.sh
RUN sed -i 's/\r$//' /usr/local/bin/entrypoint.sh && chmod +x /usr/local/bin/entrypoint.sh

ENV PORT=10000 \
    APP_ENV=production \
    APP_DEBUG=false \
    USE_EMBEDDED_DB=true \
    DB_HOST=127.0.0.1 \
    DB_PORT=3306 \
    DB_NAME=soet_college \
    DB_USER=root \
    DB_PASS="" \
    DB_CHARSET=utf8mb4

EXPOSE 10000

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
