#!/usr/bin/env bash
# Broker MQTT para dispositivos (#96): Mosquitto con TLS en 8883, usuario y clave, con el certificado
# que Caddy saca y renueva para <host>, y wss://<host>/mqtt para clientes web (#98). No toca el
# mini-erp. Idempotente: sirve para instalar, para aplicar cambios de los archivos de esta carpeta y
# para mudar de host. Va aparte de provision.sh (que tiene que haber corrido antes:
# instala Caddy). Uso (ver deploy/README.md, "Broker MQTT"):
#   sudo bash deploy/mqtt/mqtt-setup.sh <host>
set -euo pipefail

HOST="${1:?Falta el host, ej. mqtt.contax.ar}"
HERE="$(cd "$(dirname "$0")" && pwd)"
[ "$(id -u)" -eq 0 ] || { echo "Correr con sudo" >&2; exit 1; }
[[ "$HOST" =~ ^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$ ]] || { echo "Host inválido: $HOST" >&2; exit 1; }
command -v caddy >/dev/null || { echo "Falta Caddy: correr antes deploy/provision.sh" >&2; exit 1; }

apt-get install -y mosquitto mosquitto-clients openssl

# Mosquitto: configuración, ACL (se pisa: se cambia en el repo) y usuarios (se conservan)
install -m 644 "$HERE/mosquitto.conf" /etc/mosquitto/conf.d/mini-erp.conf
# root:mosquitto 0640: Mosquitto 2.0.18 pide root al arrancar (y avisa, sin fallar, que quiere
# mosquitto al recargar con SIGHUP)
install -m 640 -o root -g mosquitto "$HERE/mosquitto.acl" /etc/mosquitto/acl
[ -f /etc/mosquitto/passwd ] || install -m 640 -o root -g mosquitto /dev/null /etc/mosquitto/passwd
chown root:mosquitto /etc/mosquitto/passwd
chmod 640 /etc/mosquitto/passwd
# Tope de memoria; lo toma el reinicio de Mosquitto del final
install -d -m 755 /etc/systemd/system/mosquitto.service.d
install -m 644 "$HERE/mosquitto-limits.conf" /etc/systemd/system/mosquitto.service.d/mini-erp.conf
systemctl enable mosquitto

# Caddy: el sitio que saca el certificado y pasa /mqtt a Mosquitto, en conf.d (set-host.sh
# reescribe el Caddyfile, no conf.d). Un Caddyfile de antes del import lo recibe acá; la próxima
# corrida de set-host.sh ya lo trae.
mkdir -p /etc/caddy/conf.d
grep -q '^import /etc/caddy/conf.d/\*\.caddy' /etc/caddy/Caddyfile \
  || printf '\nimport /etc/caddy/conf.d/*.caddy\n' >> /etc/caddy/Caddyfile
# El sitio anterior queda en .bak (fuera del import) hasta que Caddy acepte el nuevo
SITE=/etc/caddy/conf.d/mqtt.caddy
rm -f "$SITE.bak"
[ ! -f "$SITE" ] || cp -p "$SITE" "$SITE.bak"
sed "s/__MQTT_HOST__/$HOST/" "$HERE/mqtt.caddy" > "$SITE"
if ! caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile; then
  if [ -f "$SITE.bak" ]; then mv -f "$SITE.bak" "$SITE"; else rm -f "$SITE"; fi
  echo "Caddy no acepta la configuración; el sitio de MQTT quedó como estaba" >&2
  exit 1
fi
rm -f "$SITE.bak"
systemctl reload caddy || systemctl restart caddy

# La copia del certificado: el script, y cuándo corre (cuando Caddy lo escribe y una vez por día)
install -m 755 "$HERE/mqtt-sync-cert.sh" /usr/local/sbin/mqtt-sync-cert
for unit in mqtt-cert-sync.service mqtt-cert-sync.path; do
  sed "s/__MQTT_HOST__/$HOST/g" "$HERE/$unit" > "/etc/systemd/system/$unit"
  chmod 644 "/etc/systemd/system/$unit"
done
install -m 644 "$HERE/mqtt-cert-sync.timer" /etc/systemd/system/
systemctl daemon-reload
systemctl enable mqtt-cert-sync.path mqtt-cert-sync.timer
systemctl restart mqtt-cert-sync.path
systemctl start mqtt-cert-sync.timer

# Caddy pide el certificado al recargar: se espera hasta 2 minutos
CRT="/var/lib/caddy/.local/share/caddy/certificates/acme-v02.api.letsencrypt.org-directory/$HOST/$HOST.crt"
echo "Esperando el certificado de $HOST..."
for _ in $(seq 1 60); do
  [ -s "$CRT" ] && break
  sleep 2
done
/usr/local/sbin/mqtt-sync-cert "$HOST"

echo
if [ -s /etc/mosquitto/certs/server.crt ]; then
  # Toma la configuración nueva aunque el certificado no haya cambiado
  systemctl restart mosquitto
  echo "Mosquitto escuchando (8883, 9001 solo en 127.0.0.1, y no 1883):"
  ss -ltn | grep -E ':(8883|9001|1883)\b' || true
  echo
  echo "Listo: mqtts://$HOST:8883 y, para la web, wss://$HOST/mqtt."
  echo "Faltan, si no están: la regla TCP 8883 (nunca la 9001) en el firewall de"
  echo "Lightsail y los usuarios (sudo bash $HERE/mqtt-user.sh <usuario>)."
else
  # Sin certificado Mosquitto no arranca; cuando Caddy lo tenga, mqtt-cert-sync.path lo copia y lo arranca
  systemctl stop mosquitto
  echo "Caddy todavía no tiene el certificado de $HOST. ¿El DNS de $HOST ya apunta a esta instancia?"
  echo "Mirá: sudo journalctl -u caddy -n 30 --no-pager. Cuando lo tenga, Mosquitto arranca solo."
fi
