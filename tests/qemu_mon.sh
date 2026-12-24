# shellcheck shell=bash
# mon <comando>: manda una línea al monitor de QEMU (-monitor unix:$MON,server,nowait).
# Lo cargan las pruebas con `. "$(dirname "$0")/qemu_mon.sh"`.
#
# DTRACE-02 (diagnóstico de `vesion`): el monitor atiende a un cliente por vez y
# cada `mon` es un socat nuevo. Con la máquina cargada, el socat siguiente puede
# llegar antes de que QEMU cierre el anterior y el connect() falla con
# "Connection refused". Antes, mon ignoraba ese error: el `sendkey r` de
# `version` nunca llegó a QEMU (verify-full-qemu-2.log: el error de socat entre
# los casos, y kbd_irqs 161 en vez de 163 = el make y el break de una tecla).
#
# Ahora: si el socat falla en el connect (el comando no se entregó), se espera
# un poco y se reintenta; cualquier otro error, o 100 intentos fallidos, es una
# falla de la prueba (nunca se pierde una tecla en silencio). Un reintento no
# puede duplicar el comando: sin conexión QEMU no leyó nada. MON_RETRIES cuenta
# los reintentos.
MON_RETRIES=0
mon() {
    local i err
    for i in $(seq 100); do
        if err=$(printf '%s\n' "$1" | socat - UNIX-CONNECT:"$MON" 2>&1 >/dev/null); then
            return 0
        fi
        case "$err" in
            *"connect("*)
                MON_RETRIES=$((MON_RETRIES + 1))
                sleep 0.05
                ;;
            *) break ;;
        esac
    done
    if declare -F fail >/dev/null; then
        fail "monitor de QEMU: no se entregó '$1' (intento $i): $err"
    fi
    echo "FAIL: monitor de QEMU: no se entregó '$1' (intento $i): $err"
    exit 1
}
