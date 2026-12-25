#!/bin/sh
set -e

# Generate config.json from environment variables
cat > /usr/share/nginx/html/assets/config/config.json <<EOF
{
  "baseUrl": "$BASE_URL",
  "seerrBaseUrl": "$SEERR_BASE_URL"
}
EOF

# Normalize CHUDDER_WEBPATH (e.g. /chudder/). FLADDER_WEBPATH still works, so
# an existing upstream compose file keeps running after switching image.
WEBPATH=$(echo "${CHUDDER_WEBPATH:-${FLADDER_WEBPATH:-/}}" | sed 's|^/*|/|; s|/*$|/|')

# Update base href in index.html (always at root of build/web)
if [ -f "/usr/share/nginx/html/index.html" ]; then
  sed -i "s|<base href=\"[^\"]*\">|<base href=\"$WEBPATH\">|g" /usr/share/nginx/html/index.html
fi

# Determine port (standard Nginx uses 80, rootless typically 8080)
if [ "$(id -u)" = "0" ]; then
    PORT=80
else
    PORT=8080
fi

if [ "$WEBPATH" = "/" ]; then
    echo "Configuring Chudder at root path"
    cat > /etc/nginx/conf.d/default.conf <<EOF
server {
    listen $PORT;
    listen [::]:$PORT;
    server_name localhost;

    # Defence in depth for the web client: no MIME sniffing, no plugins, and
    # no page address sent along to the servers it talks to. Framing stays
    # allowed: dashboards such as Organizr and Home Assistant embed the client.
    add_header X-Content-Type-Options "nosniff" always;
    add_header Referrer-Policy "no-referrer" always;
    add_header Content-Security-Policy "object-src 'none'; base-uri 'self'" always;

    # The app is 14 MB as it is and 4 MB compressed: send the compressed copies
    # the image was built with. To a proxy in front of this too, which often
    # asks in HTTP/1.0.
    gzip_static on;
    gzip_vary on;
    gzip_proxied any;
    gzip_http_version 1.0;

    location / {
        root /usr/share/nginx/html;
        index index.html;
        try_files \$uri \$uri/ /index.html;
    }
}
EOF
else
    echo "Configuring Chudder on subpath: $WEBPATH"
    WEBPATH_NO_SLASH=$(echo "$WEBPATH" | sed 's|/*$||')
    
    cat > /etc/nginx/conf.d/default.conf <<EOF
server {
    listen $PORT;
    listen [::]:$PORT;
    server_name localhost;

    # Defence in depth for the web client: no MIME sniffing, no plugins, and
    # no page address sent along to the servers it talks to. Framing stays
    # allowed: dashboards such as Organizr and Home Assistant embed the client.
    add_header X-Content-Type-Options "nosniff" always;
    add_header Referrer-Policy "no-referrer" always;
    add_header Content-Security-Policy "object-src 'none'; base-uri 'self'" always;

    # The app is 14 MB as it is and 4 MB compressed: send the compressed copies
    # the image was built with. To a proxy in front of this too, which often
    # asks in HTTP/1.0.
    gzip_static on;
    gzip_vary on;
    gzip_proxied any;
    gzip_http_version 1.0;

    # Handle the subpath
    location $WEBPATH {
        alias /usr/share/nginx/html/;
        index index.html;
        try_files \$uri \$uri/ $WEBPATH/index.html;
    }

    # Redirect without trailing slash
    location = $WEBPATH_NO_SLASH {
        return 301 $WEBPATH;
    }

    # Fallback for root or other paths
    location / {
        return 404;
    }
}
EOF
fi

exec nginx -g "daemon off;"

