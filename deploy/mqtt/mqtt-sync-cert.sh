#!/usr/bin/env bash
# Copia a Mosquitto el certificado que Caddy saca y renueva para el host de MQTT (#96) y lo reinicia si
# cambió. Caddy deja la clave en 0600 de su usuario: Mosquitto no la puede leer ahí. Lo corren
# mqtt-cert-sync.path (cuando Caddy escribe el certificado) y mqtt-cert-sync.timer (una vez por día).
# mqtt-setup.sh lo instala como /usr/local/sbin/mqtt-sync-cert. Uso: mqtt-sync-cert <host>
set -euo pipefail

HOST="${1:?Falta el host, ej. mqtt.contax.ar}"
SRC="/var/lib/caddy/.local/share/caddy/certificates/acme-v02.api.letsencrypt.org-directory/$HOST"
DST=/etc/mosquitto/certs
CRT="$SRC/$HOST.crt"
KEY="$SRC/$HOST.key"

if [ ! -s "$CRT" ] || [ ! -s "$KEY" ]; then
  echo "Caddy todavía no tiene el certificado de $HOST ($SRC)"
  exit 0
fi

# Caddy escribe el certificado y la clave por separado: se espera a que sean pareja
pubkey_of_crt() { openssl x509 -noout -pubkey -in "$CRT"; }
pubkey_of_key() { openssl pkey -pubout -in "$KEY"; }
for _ in $(seq 1 10); do
  if [ "$(pubkey_of_crt)" = "$(pubkey_of_key)" ]; then break; fi
  sleep 3
done
if [ "$(pubkey_of_crt)" != "$(pubkey_of_key)" ]; then
  echo "El certificado y la clave de $HOST no son pareja; se reintenta en la próxima corrida" >&2
  exit 1
fi

if cmp -s "$CRT" "$DST/server.crt" && cmp -s "$KEY" "$DST/server.key"; then
  echo "Certificado de $HOST sin cambios"
  exit 0
fi

install -d -m 750 -o root -g mosquitto "$DST"
install -m 644 -o root -g mosquitto "$CRT" "$DST/server.crt.new"
install -m 640 -o root -g mosquitto "$KEY" "$DST/server.key.new"
mv -f "$DST/server.crt.new" "$DST/server.crt"
mv -f "$DST/server.key.new" "$DST/server.key"
echo "Certificado de $HOST copiado a Mosquitto (vence $(openssl x509 -noout -enddate -in "$DST/server.crt" | cut -d= -f2))"

# Un reinicio (no un reload) para que tome el certificado seguro; los dispositivos se reconectan solos
if systemctl is-enabled --quiet mosquitto; then
  systemctl restart mosquitto
fi
