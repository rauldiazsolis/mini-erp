#!/usr/bin/env bash
# Alta o cambio de clave de un usuario del broker MQTT (#96), o su baja con --borrar. Genera la clave y
# muestra, una sola vez, la línea para configurar el dispositivo: MQTT:<host>,8883,<usuario>,<clave>
# (es lo único que va por la salida estándar). Con --pedir, la clave se escribe por teclado. Cada
# usuario usa solo dispositivos/<usuario>/# (mosquitto.acl). Uso (ver deploy/README.md, "Broker MQTT"):
#   sudo bash deploy/mqtt/mqtt-user.sh <usuario>
#   sudo bash deploy/mqtt/mqtt-user.sh --pedir <usuario>
#   sudo bash deploy/mqtt/mqtt-user.sh --borrar <usuario>
set -euo pipefail

[ "$(id -u)" -eq 0 ] || { echo "Correr con sudo" >&2; exit 1; }
MODO=generar
case "${1:-}" in
  --borrar) MODO=borrar; shift ;;
  --pedir) MODO=pedir; shift ;;
esac
NAME="${1:?Falta el usuario, ej. semaforo1}"
# El usuario es parte de sus temas: nada que MQTT lea distinto (/, +, #, espacios)
if ! [[ "$NAME" =~ ^[a-z0-9][a-z0-9_-]{0,63}$ ]]; then
  echo "Usuario inválido: minúsculas, dígitos, - y _ (hasta 64)" >&2
  exit 1
fi

PW=/etc/mosquitto/passwd
[ -f "$PW" ] || { echo "Falta $PW: correr antes deploy/mqtt/mqtt-setup.sh" >&2; exit 1; }

if [ "$MODO" = generar ]; then
  # El host es el del sitio que escribió mqtt-setup.sh
  SITE=/etc/caddy/conf.d/mqtt.caddy
  HOST=""
  [ ! -f "$SITE" ] || HOST="$(sed -nE 's/^([a-z0-9.-]+) \{$/\1/p' "$SITE")"
  [ -n "$HOST" ] || { echo "No encuentro el host en $SITE: correr antes deploy/mqtt/mqtt-setup.sh" >&2; exit 1; }
fi

if [ "$MODO" != borrar ] && grep -q "^$NAME:" "$PW"; then
  echo "El usuario $NAME ya existe: con una clave nueva, su dispositivo no vuelve a entrar con la anterior." >&2
  RESPUESTA=""
  read -r -p "¿Cambiarle la clave? [s/N] " RESPUESTA || true
  [[ "$RESPUESTA" =~ ^[sS]$ ]] || { echo "No cambié nada" >&2; exit 1; }
fi

case "$MODO" in
  borrar)
    mosquitto_passwd -D "$PW" "$NAME"
    echo "Usuario $NAME borrado"
    ;;
  pedir)
    mosquitto_passwd "$PW" "$NAME"
    echo "Usuario $NAME listo: temas dispositivos/$NAME/#"
    ;;
  generar)
    # 18 bytes al azar (144 bits): 24 caracteres, sin comas, "=", "+" ni "/"
    CLAVE="$(openssl rand -base64 18 | tr '+/' '-_')"
    # Por la entrada estándar (la pide dos veces), no con -b: así no se ve en la lista de procesos
    printf '%s\n%s\n' "$CLAVE" "$CLAVE" | mosquitto_passwd "$PW" "$NAME" >/dev/null
    echo >&2 # mosquitto_passwd avisa del grupo del archivo sin salto de línea; es inofensivo
    echo "Usuario $NAME listo: temas dispositivos/$NAME/#" >&2
    echo "Copiá esta línea ahora: la clave no se puede volver a ver." >&2
    echo "MQTT:$HOST,8883,$NAME,$CLAVE"
    ;;
esac
# mosquitto_passwd reescribe el archivo: se vuelven a fijar dueño y permisos (como mqtt-setup.sh)
chown root:mosquitto "$PW"
chmod 640 "$PW"

# Mosquitto relee usuarios y ACL con SIGHUP; las conexiones abiertas siguen
systemctl reload mosquitto || systemctl restart mosquitto
