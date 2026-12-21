#!/bin/sh
# Die Web-App läuft immer. Der Backup-Speicher kommt nur mit Zugangsdaten dazu.
set -eu
backup=
if [ -n "${BACKUP_USER:-}" ] && [ -n "${BACKUP_PASSWORD:-}" ]; then
  printf '%s' "$BACKUP_PASSWORD" | htpasswd -icB /run/dav/users "$BACKUP_USER"
  backup=-DBackup
elif [ -n "${BACKUP_USER:-}${BACKUP_PASSWORD:-}" ]; then
  echo 'BACKUP_USER und BACKUP_PASSWORD müssen beide gesetzt sein.' >&2
  exit 1
else
  echo 'Backup-Speicher ausgeschaltet: BACKUP_USER und BACKUP_PASSWORD fehlen.'
fi
unset BACKUP_PASSWORD
chown www-data:www-data /data /run/dav
exec httpd -DFOREGROUND $backup -f /etc/dieseldusel.conf
