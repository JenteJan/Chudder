FROM nginx:alpine

EXPOSE 80

ENV BASE_URL=""
ENV SEERR_BASE_URL=""
ENV SEERR_HEADER="null"
ENV CHUDDER_WEBPATH="/"

COPY build/web /usr/share/nginx/html
COPY docker-entrypoint.sh /docker-entrypoint.sh

# A compressed copy beside every file that gains by it, for nginx to send as it
# is: a small NAS would otherwise compress 14 MB for every visit. Not the two
# files the entrypoint writes at start, whose copies would be out of date.
RUN find /usr/share/nginx/html -type f -size +1k \
      \( -name '*.js' -o -name '*.wasm' -o -name '*.json' -o -name '*.css' -o -name '*.svg' \
         -o -name '*.ttf' -o -name '*.otf' -o -name '*.bin' \) \
      ! -path '*/assets/config/config.json' ! -name 'index.html' \
      -exec sh -c 'for file; do gzip -9 -c "$file" > "$file.gz"; done' _ {} +

RUN mkdir -p /usr/share/nginx/html/assets/config && \
    chown -R nginx:nginx /usr/share/nginx/html && \
    chmod +x /docker-entrypoint.sh && \
    chown -R nginx:nginx /etc/nginx/conf.d

CMD ["/docker-entrypoint.sh"]
