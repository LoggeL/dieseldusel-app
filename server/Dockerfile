# Aus dem Hauptordner bauen: docker build -f server/Dockerfile .
FROM ghcr.io/cirruslabs/flutter:3.41.6 AS app
WORKDIR /src
COPY pubspec.yaml pubspec.lock ./
RUN flutter pub get
COPY . .
# Öffentliche Kennung für die Google-Anmeldung. Leer: ohne Google Drive.
ARG GOOGLE_WEB_CLIENT_ID=
RUN flutter build web --release --no-web-resources-cdn --no-wasm-dry-run --dart-define=GOOGLE_WEB_CLIENT_ID=$GOOGLE_WEB_CLIENT_ID
RUN sh server/version.sh build/web

FROM httpd:2.4-alpine
COPY server/httpd.conf /etc/dieseldusel.conf
COPY server/start.sh /usr/local/bin/start-dieseldusel
COPY --from=app /src/build/web /app
RUN echo 'Anmeldung erforderlich' > /app/401.txt
EXPOSE 8080
CMD ["sh", "/usr/local/bin/start-dieseldusel"]
