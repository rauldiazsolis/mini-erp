#!/usr/bin/env bash
# Alta o cambio de clave de un usuario del broker MQTT (#96), o su baja con --borrar. La clave se pide
# por teclado (no queda en el historial) o, con --generar, es una al azar que se muestra una sola vez.
# Cada usuario usa solo dispositivos/<usuario>/#, más lo que le dé mosquitto.acl.
# Uso (ver deploy/README.md, "Broker MQTT"):
#   sudo bash deploy/mqtt/mqtt-user.sh <usuario>
#   sudo bash deploy/mqtt/mqtt-user.sh --generar <usuario>
#   sudo bash deploy/mqtt/mqtt-user.sh --borrar <usuario>
set -euo pipefail

[ "$(id -u)" -eq 0 ] || { echo "Correr con sudo" >&2; exit 1; }
ACCION=pedir
case "${1:-}" in
  --borrar) ACCION=borrar; shift ;;
  --generar) ACCION=generar; shift ;;
esac
NAME="${1:?Falta el usuario, ej. semaforo1}"
# El usuario es parte de sus temas: nada que MQTT lea distinto (/, +, #, espacios)
if ! [[ "$NAME" =~ ^[a-z0-9][a-z0-9_-]{0,63}$ ]]; then
  echo "Usuario inválido: minúsculas, dígitos, - y _ (hasta 64)" >&2
  exit 1
fi

PW=/etc/mosquitto/passwd
[ -f "$PW" ] || { echo "Falta $PW: correr antes deploy/mqtt/mqtt-setup.sh" >&2; exit 1; }

if [ "$ACCION" = borrar ]; then
  mosquitto_passwd -D "$PW" "$NAME"
  echo "Usuario $NAME borrado"
elif [ "$ACCION" = generar ]; then
  # 32 bytes al azar. Entra por stdin, dos veces como por teclado: en un argumento la vería cualquier ps
  CLAVE="$(openssl rand -hex 32)"
  printf '%s\n%s\n' "$CLAVE" "$CLAVE" | mosquitto_passwd "$PW" "$NAME" >/dev/null
  echo "Usuario $NAME listo. Su clave (no se vuelve a mostrar):"
  echo "$CLAVE"
else
  mosquitto_passwd "$PW" "$NAME"
  echo "Usuario $NAME listo: temas dispositivos/$NAME/# (más lo que le dé mosquitto.acl)"
fi
# mosquitto_passwd reescribe el archivo: se vuelven a fijar dueño y permisos (como mqtt-setup.sh)
chown root:mosquitto "$PW"
chmod 640 "$PW"

# Mosquitto relee usuarios y ACL con SIGHUP; las conexiones abiertas siguen
systemctl reload mosquitto || systemctl restart mosquitto
