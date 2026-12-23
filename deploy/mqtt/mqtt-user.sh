#!/usr/bin/env bash
# Alta o cambio de clave de un usuario del broker MQTT (#96), o su baja con --borrar. La clave se pide
# por teclado (no queda en el historial). Cada usuario usa solo dispositivos/<usuario>/# (mosquitto.acl).
# Uso (ver deploy/README.md, "Broker MQTT"):
#   sudo bash deploy/mqtt/mqtt-user.sh <usuario>
#   sudo bash deploy/mqtt/mqtt-user.sh --borrar <usuario>
set -euo pipefail

[ "$(id -u)" -eq 0 ] || { echo "Correr con sudo" >&2; exit 1; }
BORRAR=no
if [ "${1:-}" = "--borrar" ]; then
  BORRAR=si
  shift
fi
NAME="${1:?Falta el usuario, ej. semaforo1}"
# El usuario es parte de sus temas: nada que MQTT lea distinto (/, +, #, espacios)
if ! [[ "$NAME" =~ ^[a-z0-9][a-z0-9_-]{0,63}$ ]]; then
  echo "Usuario inválido: minúsculas, dígitos, - y _ (hasta 64)" >&2
  exit 1
fi

PW=/etc/mosquitto/passwd
[ -f "$PW" ] || { echo "Falta $PW: correr antes deploy/mqtt/mqtt-setup.sh" >&2; exit 1; }

if [ "$BORRAR" = si ]; then
  mosquitto_passwd -D "$PW" "$NAME"
  echo "Usuario $NAME borrado"
else
  mosquitto_passwd "$PW" "$NAME"
  echo "Usuario $NAME listo: temas dispositivos/$NAME/#"
fi
# mosquitto_passwd reescribe el archivo: se vuelven a fijar dueño y permisos (como mqtt-setup.sh)
chown root:mosquitto "$PW"
chmod 640 "$PW"

# Mosquitto relee usuarios y ACL con SIGHUP; las conexiones abiertas siguen
systemctl reload mosquitto || systemctl restart mosquitto
