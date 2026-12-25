#!/usr/bin/env bash
# OBS-02: historial del shell (`history`, flechas arriba/abajo del teclado
# PS/2) y `top`, la instantánea de zonas y procesos (docs/trace.md
# «Historial y top»).
#
# A. Historial. `history clear` lo vacía (después `history` solo se lista a
#    sí mismo). `echo primero`, `version`, `uptime`, `uptime` (repetida: no
#    se guarda dos veces) y `history` salen numerados en orden.
# B. Flechas por el monitor de QEMU (`sendkey up|down`, scancodes E0 48 / E0
#    50 y sus break E0 C8 / E0 D0):
#    - up + ret con la línea vacía vuelve a correr el comando anterior
#      (`history`) y no lo guarda otra vez;
#    - up up + ret corre `uptime`; 20 x up se queda en la más vieja
#      (`echo primero`); up up up down + ret corre la de al lado (`uptime`);
#    - up down + ret y `echo nada` + down + ret dejan la línea vacía (no
#      corre nada ni se guarda);
#    - el historial queda exacto; 20 comandos más llenan el anillo de 16 y
#      se pisan los más viejos.
#    `irqs` sigue con kbd_lost 0 y kbd_chars cuenta las flechas.
# C. Errores, uno por causa: `history foo` (1 subcomando-desconocido),
#    `history clear x` (2 sobra-argumento, sin vaciar), `top x` y `uptime x`
#    (sobra-argumento).
# D. `top` sin zonas: encabezado global (ticks, up, marcos libres/total,
#    zonas=1 activas=0 procesos=0), la zona global y `(sin procesos)`.
# E. Con una zona en segundo plano (g1, gasta, mem=16, dquota=50): `top` (sin
#    `shell busy`) muestra zonas=2 activas=1 procesos=1, la fila de g1
#    running con 1 proceso, páginas/16 y dquota 50, y su proceso (pid 1, zona
#    1) con ticks que suben entre dos `top`. `history` y up + ret también
#    andan; `rep 30 top;history;ps` termina y `lock` queda todo libre con
#    bug=0 viejos=0 desorden=0 (sin deadlock entre LK_ZONE y LK_CON). `zone
#    halt g1` deja pag=0 y `top` vuelve a procesos=0.
#
# Sin `sleep` como sincronización: cada comando espera su prompt en COM1.
# Uso: tests/qemu_obs02_test.sh [imagen]. Necesita qemu-system-x86_64 y socat.
# OBS02_SERIAL=ruta guarda el serial.
set -u
IMAGE=${1:-build/lapageriaos.img}
SOCAT=$(command -v socat) || { echo "FAIL: falta socat"; exit 1; }
[ -f "$IMAGE" ] || { echo "FAIL: no hay imagen $IMAGE"; exit 1; }
TMP=$(mktemp -d); MON=$TMP/mon.sock; SERIAL=$TMP/serial.log
DATA=$TMP/data.img
BOOT=$TMP/boot.img
QPID=""
OUT=""
cp "$IMAGE" "$BOOT"
dd if=/dev/zero of="$DATA" bs=512 count=2048 status=none

stop_qemu() {
    if [ -n "${QPID:-}" ] && kill -0 "$QPID" 2>/dev/null; then
        echo quit | "$SOCAT" - UNIX-CONNECT:"$MON" >/dev/null 2>&1 || true
        local i
        for i in $(seq 100); do
            if ! kill -0 "$QPID" 2>/dev/null; then
                wait "$QPID" 2>/dev/null || true
                QPID=""
                return 0
            fi
            sleep 0.1
        done
        kill "$QPID" 2>/dev/null || true
        wait "$QPID" 2>/dev/null || true
        QPID=""
    fi
}
trap 'stop_qemu; if [ -n "${OBS02_SERIAL:-}" ]; then tr -d "\r" < "$SERIAL" > "$OBS02_SERIAL"; fi; rm -rf "$TMP"' EXIT

fail() {
    echo "FAIL: $*"
    echo "--- serial (últimas 60 líneas) ---"
    tr -d '\r' < "$SERIAL" 2>/dev/null | tail -60 || true
    exit 1
}

prompts() { grep -c "lapageria> " "$SERIAL" 2>/dev/null || true; }
# 0 si el serial termina en el prompt (el shell espera una tecla).
idle() { [ "$(tail -c 11 "$SERIAL" 2>/dev/null)" = "lapageria> " ]; }

start_qemu() {
    : > "$SERIAL"
    rm -f "$MON"
    # shellcheck disable=SC2086
    qemu-system-x86_64 -cpu qemu64 ${QEMU_EXTRA:-} -drive format=raw,file="$BOOT" \
        -drive file="$DATA",format=raw,if=ide,index=1 \
        -display none -no-reboot \
        -serial file:"$SERIAL" -monitor unix:"$MON",server,nowait &
    QPID=$!
    local i
    for i in $(seq 100); do
        [ -S "$MON" ] && break
        kill -0 "$QPID" 2>/dev/null || fail "qemu terminó al arrancar"
        sleep 0.05
    done
    for i in $(seq 1200); do
        [ "$(prompts)" -ge 1 ] && return 0
        kill -0 "$QPID" 2>/dev/null || fail "qemu terminó antes del prompt"
        sleep 0.05
    done
    fail "no apareció el prompt del shell"
}

# send <sendkey...>: una secuencia de teclas por el monitor. Como
# tests/qemu_mon.sh: un connect() rechazado se reintenta; cualquier otro error
# falla la prueba. Ninguna tecla se pierde en silencio.
send() {
    local seq="" k i err
    for k in "$@"; do seq="${seq}sendkey $k"$'\n'; done
    for i in $(seq 100); do
        if err=$(printf '%s' "$seq" | "$SOCAT" -t 0.3 - UNIX-CONNECT:"$MON" 2>&1 >/dev/null); then
            return 0
        fi
        case "$err" in
            *"connect("*) sleep 0.05 ;;
            *) break ;;
        esac
    done
    fail "monitor de QEMU: no se entregó '$*': $err"
}

# Teclas del texto $1 (sin ret).
textkeys() {
    local s=$1 i c
    KEYS=()
    for ((i = 0; i < ${#s}; i++)); do
        c=${s:i:1}
        case "$c" in
            " ") KEYS+=(spc) ;; "-") KEYS+=(minus) ;; "/") KEYS+=(slash) ;;
            ".") KEYS+=(dot) ;; "=") KEYS+=(equal) ;; ";") KEYS+=(semicolon) ;;
            *) KEYS+=("$c") ;;
        esac
    done
}

# runkeys <tope s> <tecla...>: manda las teclas (la última suele ser ret) y
# espera un prompt nuevo; OUT es lo que salió desde antes de las teclas.
runkeys() {
    local cap=$1 before off i
    shift
    before=$(prompts)
    off=$(wc -c < "$SERIAL" | tr -d ' ')
    send "$@"
    for ((i = 0; i < cap * 20; i++)); do
        if [ "$(prompts)" -gt "$before" ]; then
            OUT=$(tail -c +$((off + 1)) "$SERIAL" | tr -d '\r')
            return 0
        fi
        kill -0 "$QPID" 2>/dev/null || fail "qemu terminó durante: $*"
        sleep 0.05
    done
    OUT=$(tail -c +$((off + 1)) "$SERIAL" | tr -d '\r')
    fail "sin prompt (tope ${cap}s) tras las teclas: $*"
}

run() {
    textkeys "$1"
    runkeys "${2:-60}" "${KEYS[@]}" ret
    if printf '%s\n' "$OUT" | grep -q "^shell busy"; then
        fail "'$1' dio shell busy: $(flat)"
    fi
}

flat() { printf '%s' "$OUT" | tr '\n' '|' | tr -d '\010'; }
has() { printf '%s\n' "$OUT" | grep -qxF -- "$1"; }
want() { has "$1" || fail "falta la línea '$1' ($(flat))"; }
wantre() { printf '%s\n' "$OUT" | grep -qxE -- "$1" || fail "ninguna línea como /$1/ ($(flat))"; }
nothave() { printf '%s\n' "$OUT" | grep -qF -- "$1" && fail "no debía salir '$1' ($(flat))"; return 0; }
# Las líneas `history <n> ...` de OUT, separadas por '|'.
hlist() { printf '%s\n' "$OUT" | grep -E '^history [0-9]+ ' | tr '\n' '|'; }
wanth() {
    local got
    got=$(hlist)
    [ "$got" = "$1" ] || fail "history debía ser '$1' y es '$got'"
}
# Campo k=v de la línea `top ticks=...`.
topf() { printf '%s\n' "$OUT" | grep -m1 '^top ticks=' | tr ' ' '\n' | sed -n "s/^$1=//p"; }

start_qemu

# ---- A. historial ----
run "history clear"
want "history clear ok"
run "history"
wanth "history 1 history|"
run "history clear"
run "echo primero"
want "primero"
run "version"
want "LapageriaOS 0.8 - kernel written in Copihue v0.42.5"
run "uptime"
wantre 'uptime [0-9]+\.[0-9]{2}s ticks=[0-9]+'
run "uptime"
run "history"
wanth "history 1 echo primero|history 2 version|history 3 uptime|history 4 history|"
echo "ok   A. history clear vacía; echo/version/uptime/uptime(repetida)/history numerados en orden, sin duplicado consecutivo"

# ---- B. flechas ----
runkeys 30 up ret
[ "$(printf "%s\n" "$OUT" | head -1)" = history ] || fail "up + ret con la línea vacía no mostró 'lapageria> history' ($(flat))"
wanth "history 1 echo primero|history 2 version|history 3 uptime|history 4 history|"
echo "ok   B1. up + ret vuelve a correr 'history' (el comando anterior) y no lo guarda dos veces"

runkeys 30 up up ret
wantre 'uptime [0-9]+\.[0-9]{2}s ticks=[0-9]+'
ups=()
for _ in $(seq 20); do ups+=(up); done
runkeys 30 "${ups[@]}" ret
want "primero"
runkeys 30 up up up down ret
wantre 'uptime [0-9]+\.[0-9]{2}s ticks=[0-9]+'
has "primero" && fail "up up up down no debía correr echo primero ($(flat))"
echo "ok   B2. up up corre uptime; 20 x up se queda en la más vieja (echo primero); up up up down corre la de al lado (uptime)"

before=$(prompts)
runkeys 30 up down ret
printf '%s\n' "$OUT" | tail -n +2 | grep -qE '^(history|uptime|primero|LapageriaOS)' && fail "up down + ret debía dejar la línea vacía ($(flat))"
textkeys "echo nada"
runkeys 30 "${KEYS[@]}" down ret
has "nada" && fail "echo nada + down no debía correr ($(flat))"
run "history"
wanth "history 1 echo primero|history 2 version|history 3 uptime|history 4 history|history 5 uptime|history 6 echo primero|history 7 uptime|history 8 history|"
echo "ok   B3. up down y 'echo nada' + down dejan la línea vacía (no corre ni se guarda); historial exacto"

run "irqs"
want "kbd_lost 0"
wantre 'kbd_chars [0-9]+'
for i in $(seq 20); do run "echo r$i"; done
run "history"
exp=""
for i in $(seq 6 20); do exp="${exp}history $((i - 5)) echo r$i|"; done
exp="${exp}history 16 history|"
wanth "$exp"
echo "ok   B4. kbd_lost 0; el anillo guarda 16 entradas y pisa las más viejas (echo r6 .. echo r20, history)"

# ---- C. errores ----
run "history foo"
want "history fail 1 subcomando-desconocido (uso: history [clear])"
run "history clear x"
want "history fail 2 sobra-argumento (uso: history [clear])"
run "history"
[ "$(hlist | tr '|' '\n' | grep -c .)" = 16 ] || fail "'history clear x' no debía vaciar el historial: $(hlist)"
run "top x"
want "top fail 1 sobra-argumento (uso: top)"
nothave "top ticks="
run "uptime x"
want "uptime fail 1 sobra-argumento (uso: uptime)"
echo "ok   C. history foo (1), history clear x (2, sin vaciar), top x, uptime x: cada error con su línea"

# ---- D. top sin zonas ----
run "top"
wantre 'top ticks=[0-9]+ up=[0-9]+\.[0-9]{2}s marcos=[0-9]+/[0-9]+ zonas=1 activas=0 procesos=0'
want " ZONA NOMBRE           ESTADO      PROCS  PAG/CUOTA DQUOTA"
wantre ' +0 global +global +0 +[0-9]+/[0-9]+ +-'
want "  PID ZONA ESTADO       TICKS"
want "    (sin procesos)"
fr=$(topf marcos)
[ "${fr%/*}" -gt 0 ] && [ "${fr%/*}" -le "${fr#*/}" ] || fail "marcos libres/total sin sentido: $fr"
echo "ok   D. top sin zonas: encabezado (marcos=$fr), zona global, sin procesos"

# ---- E. top con una zona en segundo plano ----
run "fs format" 60
want "fs format ok"
run "fork plant" 120
want "fork plant ok"
run "fs mkdir /m"
for l in "name=g1" "program=gasta" "mem=16"; do
    run "fs append /m/g1 $l"
    want "fs append ok"
done
run "zone create /m/g1"
want "zone created 1 g1 defined"
run "zone dquota g1 50"
want "zone dquota g1 50 ok"
run "zone boot g1 bg" 60
want "zone boot bg g1 pid=1"
# gasta escribe `gasta` una sola vez al arrancar. Si sale después del prompt de
# `zone boot`, el shell reimprime el prompt debajo (shell_reprompt), pero recién
# cuando llega la próxima tecla: ese prompt extra caería dentro del próximo
# comando y runkeys lo tomaría por su fin (y el comando siguiente cortaría su
# OUT a mitad de salida). Se espera la línea `gasta`; si quedó después del
# último prompt, un ret con la línea vacía (no corre ni se guarda) saca el
# prompt reimpreso y el suyo, y se esperan los dos con el shell en el prompt.
for ((i = 0; i < 60 * 20; i++)); do
    tr -d '\r' < "$SERIAL" | grep -qx gasta && break
    kill -0 "$QPID" 2>/dev/null || fail "qemu terminó esperando la salida de gasta"
    sleep 0.05
done
tr -d '\r' < "$SERIAL" | grep -qx gasta || fail "g1 no escribió 'gasta' (tope 60s)"
if ! idle; then
    [ "$(tr -d '\r' < "$SERIAL" | tail -c 6)" = gasta ] || fail "tras gasta el serial no termina en 'gasta' ni en el prompt"
    before=$(prompts)
    send ret
    for ((i = 0; i < 30 * 20; i++)); do
        [ "$(prompts)" -ge $((before + 2)) ] && idle && break
        kill -0 "$QPID" 2>/dev/null || fail "qemu terminó esperando el prompt reimpreso"
        sleep 0.05
    done
    [ "$(prompts)" -ge $((before + 2)) ] && idle || fail "ret tras gasta: sin el prompt reimpreso y el propio (tope 30s)"
fi
run "spin 30"
run "top"
wantre 'top ticks=[0-9]+ up=[0-9]+\.[0-9]{2}s marcos=[0-9]+/[0-9]+ zonas=2 activas=1 procesos=1'
wantre ' +1 g1 +running +1 +[0-9]+/16 +50'
row1=$(printf '%s\n' "$OUT" | grep -E '^ +1 +1 +(corre|listo) +[0-9]+$') || fail "top sin la fila del proceso pid 1 zona 1 ($(flat))"
t1=$(printf '%s\n' "$row1" | awk '{print $4}')
f1=$(topf marcos)
run "spin 30"
run "top"
row2=$(printf '%s\n' "$OUT" | grep -E '^ +1 +1 +(corre|listo) +[0-9]+$') || fail "segundo top sin la fila del proceso ($(flat))"
t2=$(printf '%s\n' "$row2" | awk '{print $4}')
[ "$t2" -gt "$t1" ] || fail "los ticks de gasta no subieron entre dos top: $t1 -> $t2"
[ "${f1%/*}" -lt "${fr%/*}" ] || fail "con g1 viva los marcos libres debían bajar: $fr -> $f1"
echo "ok   E1. top con g1 en segundo plano: zonas=2 activas=1 procesos=1, g1 running 1 proc pag/16 dquota 50, pid 1 ticks $t1 -> $t2, marcos $fr -> $f1"

run "history"
printf '%s\n' "$OUT" | grep -qE '^history [0-9]+ top$' || fail "history con zonas en segundo plano no lista 'top' ($(flat))"
runkeys 30 up ret
[ "$(printf "%s\n" "$OUT" | head -1)" = history ] || fail "up + ret con zonas en segundo plano no volvió a correr history ($(flat))"
runkeys 30 up up ret
wantre ' +1 g1 +running +1 +[0-9]+/16 +50'
run "rep 30 top;history;ps" 120
wantre 'rep fin n=30 ticks=[0-9]+ cambios=[0-9]+ parks=[0-9]+'
[ "$(printf '%s\n' "$OUT" | grep -c '^top ticks=')" = 30 ] || fail "rep 30 top no imprimió 30 encabezados"
run "lock"
wantre 'lock fs=libre zone=libre net=libre con=[a-z0-9]+ .* viejos=0 bug=0 desorden=0 .*'
echo "ok   E2. history, up + ret y rep 30 top;history;ps con g1 corriendo, sin shell busy ni deadlock; lock libre, bug=0 viejos=0 desorden=0"

run "zone halt g1" 60
want "zone halted g1 pag=0"
run "top"
wantre 'top ticks=[0-9]+ up=[0-9]+\.[0-9]{2}s marcos=[0-9]+/[0-9]+ zonas=2 activas=0 procesos=0'
wantre ' +1 g1 +halted +0 +0/16 +50'
want "    (sin procesos)"
printf '%s\n' "$OUT" | grep -q 'user killed\|zone leak' && fail "fuga o proceso muerto ($(flat))"
echo "ok   E3. zone halt g1: pag=0; top halted, procesos=0"
echo "ok   qemu_obs02_test"
