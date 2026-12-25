#!/usr/bin/env bash
# ZONA-QUOTA-01: cuota de bloques en disco por zona (docs/zonas.md «Cuota de
# disco», docs/fs.md «Cuota de disco por zona»). Dos arranques de QEMU sobre el
# MISMO disco de datos. El programa de la zona es fsw en modo q (src/user/
# fsw.lap): `modo` = q<s><nombre> escribe <nombre> (48 bytes, syscall 6) en la
# raíz de la zona y lo relee: `fsw q <nombre> w=<6> r=<7> ok=<0|1>`.
#
#   Arranque 1. Bordes de `zone dquota` (30, 50, 80). Zona zq con cuota 6: la
#       raíz usa 4 bloques (directorio con su inodo y modo), el archivo a (2
#       bloques) entra justo (6/6); b no: -122 (ZONE_E_DQUOTA), niega=1,
#       zone-deny con a 6 b 6, b no existe, a intacto, fs scrub ok y fs stat
#       sin cambios. Reescribir a (no crece) sí pasa. `zone save` escribe
#       dquota=6; manifiestos a mano: sin dquota (de antes) carga sin cuota,
#       dquota=abc, 0, -, 2000 dan 80, una clave extra 73. `zone create` con
#       dquota=4 la toma y con dquota=x da 80.
#   Arranque 2. zq se carga con dquota=6 (zone ls, zone dquota, fs stat) y b
#       sigue negada (-122, niega=1). Cuota 8: b pasa y se lee bien. Cuota 0
#       (sin tope): c pasa; `zone save` vuelve al manifiesto sin línea dquota.
#
# La imagen de arranque se copia al directorio temporal; el disco de datos es nuevo.
# Uso: tests/qemu_zquota_test.sh [imagen]
# Necesita: qemu-system-x86_64, socat, gzip, od.
set -u
IMAGE=${1:-build/lapageriaos.img}
DATA_SRC=$(dirname "$IMAGE")/data.img
if [ ! -f "$DATA_SRC" ]; then echo "FAIL: no data image $DATA_SRC"; exit 1; fi
SOCAT=$(command -v socat) || { echo "FAIL: falta socat"; exit 1; }
command -v gzip >/dev/null || { echo "FAIL: falta gzip"; exit 1; }
TMP=$(mktemp -d); MON=$TMP/mon.sock; SERIAL=$TMP/serial.log
DATA=$TMP/data.img
BOOT=$TMP/boot.img
cp "$IMAGE" "$BOOT"
QPID=""
SECTORS=$(( $(wc -c < "$DATA_SRC") / 512 ))
dd if=/dev/zero of="$DATA" bs=512 count="$SECTORS" status=none

stop_qemu() {
    if [ -n "${QPID:-}" ] && kill -0 "$QPID" 2>/dev/null; then
        echo quit | socat - UNIX-CONNECT:"$MON" >/dev/null 2>&1 || true
        local i
        for i in $(seq 50); do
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
trap 'stop_qemu; rm -rf "$TMP"' EXIT

fail() {
    echo "FAIL: $*"
    echo "--- serial ---"
    tr -d '\r' < "$SERIAL" 2>/dev/null | tail -60 || true
    exit 1
}

start_qemu() {
    : > "$SERIAL"
    rm -f "$MON"
    qemu-system-x86_64 -cpu qemu64 -drive format=raw,file="$BOOT" \
        -drive file="$DATA",format=raw,if=ide,index=1 \
        -display none -no-reboot \
        -serial file:"$SERIAL" -monitor unix:"$MON",server,nowait &
    QPID=$!
    sleep 0.5
    kill -0 "$QPID" 2>/dev/null || fail "qemu did not start"
    local i
    for i in $(seq 150); do grep -q "lapageria> " "$SERIAL" 2>/dev/null && break; sleep 0.2; done
    grep -q "lapageria> " "$SERIAL" || fail "no shell prompt"
}

mon() { echo "$1" | socat - UNIX-CONNECT:"$MON" >/dev/null; }
typeline() {
    local s=$1 i c k
    for ((i = 0; i < ${#s}; i++)); do
        c=${s:i:1}
        case "$c" in " ") k=spc ;; "-") k=minus ;; "/") k=slash ;; ".") k=dot ;; "=") k=equal ;; ",") k=comma ;; *) k=$c ;; esac
        mon "sendkey $k"
    done
    mon "sendkey ret"
    sleep 0.2
}
prompts() { grep -c "lapageria> " "$SERIAL" 2>/dev/null || true; }
typewait() {
    local before n i
    before=$(prompts)
    typeline "$1"
    for i in $(seq "$2"); do
        n=$(prompts)
        if [ "${n:-0}" -gt "${before:-0}" ]; then return 0; fi
        sleep 0.1
    done
    fail "no prompt after: $1"
}
has() { tr -d '\r' < "$SERIAL" | grep -qx -- "$1"; }
lacks() { if has "$1"; then fail "no debía salir '$1'"; fi; }
# Salida de la última corrida del comando $1 (hasta el prompt siguiente).
win() {
    tr -d '\r' < "$SERIAL" | awk -v c="lapageria> $1" '
        $0 == c { buf = ""; cap = 1; next }
        cap && /^lapageria> / { cap = 0 }
        cap { buf = buf $0 "\n" }
        END { printf "%s", buf }'
}
# want <comando> <línea exacta>: corre el comando y exige la línea en su salida.
want() {
    typewait "$1" "${3:-50}"
    win "$1" | grep -qx -- "$2" || fail "'$1' debía dar '$2': $(win "$1" | tr '\n' '|')"
}
# Exige la línea en la salida de la última corrida de $1 (sin volver a correrlo).
inwin() { win "$1" | grep -qx -- "$2" || fail "'$1' sin '$2': $(win "$1" | tr '\n' '|')"; }
# mf <archivo> <línea>...: escribe un archivo nuevo, una línea por `fs append`.
mf() {
    local f=$1 l
    shift
    typewait "fs rm $f" 30
    for l in "$@"; do
        typewait "fs append $f $l" 30
        win "fs append $f $l" | grep -qx 'fs append ok' || fail "fs append $f $l: $(win "fs append $f $l" | tr '\n' '|')"
    done
}
# CRC-32 (el de blk.lap: el de gzip) de las líneas $@ con su '\n'.
crc() { printf '%s\n' "$@" | gzip -c | tail -c 8 | head -c 4 | od -An -tx4 | tr -d ' \n'; }
# smf <archivo> <línea>...: manifiesto guardado escrito a mano con su línea crc.
smf() {
    local f=$1
    shift
    mf "$f" "$@" "crc=$(crc "$@")"
}
# Línea `zone list` de la zona $1.
zl() { typewait "zone list" 30; win "zone list" | grep "^zone list [0-9]* $1 "; }
# Espera (hasta $2 décimas) una línea exacta en la consola.
waitline() {
    local i
    for i in $(seq "$2"); do has "$1" && return 0; sleep 0.1; done
    fail "no salió '$1'"
}



# Contenido que fsw escribe con semilla $1 (un byte): byte j = 'a' + (s + j) % 26.
pat() {
    local s j out=""
    s=$(printf '%d' "'$1")
    for ((j = 0; j < 48; j++)); do out+=$(printf "\\$(printf '%03o' $((97 + (s + j) % 26)))"); done
    printf '%s' "$out"
}
# zboot <modo>: escribe modo en la raíz de zq y corre la zona hasta que sale.
zboot() {
    want "fs write /zonas/zq/modo $1" "fs write ok"
    typewait "zone boot zq" 300
    win "zone boot zq" | grep -qx "zone boot end zq estado=exited pag=0" || fail "zone boot zq ($1): $(win 'zone boot zq' | tr '\n' '|')"
    win "zone boot zq" | grep -q 'zone leak\|user killed' && fail "zone boot zq ($1): fuga o proceso muerto"
    return 0
}
# zq_ls: la línea de zq en `zone ls`.
zq_ls() { typewait "zone ls" 30; win "zone ls" | grep "^zone [0-9]* zq root=/zonas/zq "; }
GOOD_BODY() { printf '%s\n' "lzm=1" "name=$1" "program=fsw" "mem=16" "procs=2" "cpu=-" "cputot=-" "syscalls=1,5,6,7" "ip=-" "autoboot=0"; }
PA=$(pat a)
PZ=$(pat z)
PB=$(pat b)
PC=$(pat c)

# ================= Arranque 1 =================
start_qemu
typewait "fs format" 50
want "fork plant" "fork plant ok" 600
want "trace on zone-deny" "trace on zone-deny"
want "trace clear" "trace clear"
typewait "fs mkdir /m" 30
mf /m/zq "name=zq" "program=fsw" "mem=16" "syscalls=1,5,6,7"
want "zone create /m/zq" "zone created 1 zq defined"

want "zone dquota nada 3" "zone fail 30 zona-inexistente"
want "zone dquota global 3" "zone fail 50 zona-sin-manifiesto"
want "zone dquota zq abc" "zone fail 80 dquota-invalida"
want "zone dquota zq 1025" "zone fail 80 dquota-invalida"
want "zone dquota zq 5x" "zone fail 80 dquota-invalida"
want "zone dquota zq 3 4" "zone fail 80 dquota-invalida"
want "zone dquota zq -1" "zone fail 80 dquota-invalida"
want "zone dquota zq" "zone dquota zq usados=1 cuota=-"
zq_ls | grep -q " dquota=" && fail "zq sin cuota no debía mostrar dquota= en zone ls"
echo "ok   (1) zone dquota: zona inexistente 30, global 50, abc/1025/5x/dos valores/-1 80 dquota-invalida; sin cuota: usados=1 cuota=- (la raíz vacía es su inodo)"

want "fs write /zonas/zq/modo qaa" "fs write ok"
want "zone dquota zq" "zone dquota zq usados=4 cuota=-"
want "zone dquota zq 6" "zone dquota zq 6 ok"
zq_ls | grep -q " niega=0 .* dquota=6$" || fail "zone ls zq sin dquota=6: $(zq_ls)"
typewait "fs stat" 50
inwin "fs stat" "fs stat zona zq bloques=4 cuota=6"
zboot qaa
inwin "zone boot zq" "fsw q a w=0 r=48 ok=1"
want "fs cat /zonas/zq/a" "fs live $PA"
want "zone dquota zq" "zone dquota zq usados=6 cuota=6"
echo "ok   (1) cuota 6 con 4 usados: la zona escribe a (2 bloques) y queda justo en 6/6; a se lee bien"

typewait "fs stat" 50
ST0=$(win "fs stat" | grep -v '^fs stat zona ')
zboot qbb
inwin "zone boot zq" "fsw q b w=-122 r=-7 ok=0"
zq_ls | grep -q " niega=1 .* dquota=6$" || fail "zone ls zq sin niega=1: $(zq_ls)"
want "fs cat /zonas/zq/b" "fs fail 7"
want "fs cat /zonas/zq/a" "fs live $PA"
want "zone dquota zq" "zone dquota zq usados=6 cuota=6"
want "fs scrub" "fs scrub ok bloques=[0-9]*"
typewait "fs stat" 50
[ "$(win "fs stat" | grep -v '^fs stat zona ')" = "$ST0" ] || fail "fs stat cambió con la escritura negada: [$ST0] -> [$(win 'fs stat' | tr '\n' '|')]"
inwin "fs stat" "fs stat zona zq bloques=6 cuota=6"
typewait "trace dump" 200
win "trace dump" | grep -q "^t [0-9]* zone-deny pid [0-9]* a 6 b 6 z 1 " || fail "trace dump sin zone-deny a 6 b 6 z 1: $(win 'trace dump' | tr '\n' '|')"
[ "$(win "trace dump" | grep -c ' zone-deny ')" = 1 ] || fail "trace dump: esperaba un solo zone-deny: $(win 'trace dump' | tr '\n' '|')"
echo "ok   (1) b pasaría a 8/6: -122 (ZONE_E_DQUOTA), niega=1, un zone-deny a 6 b 6; b no existe, a intacto, fs scrub ok y el uso del disco no cambió (ni un bloque asignado)"

zboot qza
inwin "zone boot zq" "fsw q a w=0 r=48 ok=1"
want "fs cat /zonas/zq/a" "fs live $PZ"
want "zone dquota zq" "zone dquota zq usados=6 cuota=6"
zq_ls | grep -q " niega=1 " || fail "reescribir a no debía sumar niega: $(zq_ls)"
echo "ok   (1) reescribir a (no crece) pasa aunque la zona esté en 6/6"

want "zone save zq" "zone save zq ok autoboot=0 bytes=[0-9]*"
typewait "fs cat /etc/zonas/zq" 30
inwin "fs cat /etc/zonas/zq" "dquota=6"
win "fs cat /etc/zonas/zq" | grep -A1 -x "autoboot=0" | grep -qx "dquota=6" || fail "dquota=6 no va justo después de autoboot: $(win 'fs cat /etc/zonas/zq' | tr '\n' '|')"
want "zone show zq" "zone show zq name=zq program=fsw mem=16 procs=2 cpu=- cputot=- syscalls=1,5,6,7 ip=- autoboot=0 dquota=6"
want "zone disk" "zone disk zq ok autoboot=0 definida"
echo "ok   (1) zone save zq: el manifiesto lleva dquota=6 (después de autoboot, dentro del CRC); zone show lo muestra"

smf /etc/zonas/old $(GOOD_BODY old)
smf /etc/zonas/qa $(GOOD_BODY qa) "dquota=abc"
smf /etc/zonas/q0 $(GOOD_BODY q0) "dquota=0"
smf /etc/zonas/qd $(GOOD_BODY qd) "dquota=-"
smf /etc/zonas/qh $(GOOD_BODY qh) "dquota=2000"
smf /etc/zonas/qx $(GOOD_BODY qx) "xquota=3"
smf /etc/zonas/q2 $(GOOD_BODY q2) "dquota=3" "dquota=3"
BAD=("qa 80 dquota-invalida" "q0 80 dquota-invalida" "qd 80 dquota-invalida" "qh 80 dquota-invalida"
     "qx 73 manifiesto-corrupto" "q2 73 manifiesto-corrupto")
typewait "zone disk" 50
for b in "${BAD[@]}"; do
    set -- $b
    inwin "zone disk" "zone disk $1 fail $2 $3"
done
inwin "zone disk" "zone disk old ok autoboot=0 sin-cargar"
inwin "zone disk" "zone disk total=8"
echo "ok   (1) manifiestos guardados: sin dquota (formato de antes) se lee; dquota=abc, 0, -, 2000: 80 dquota-invalida; clave extra o dquota repetida: 73"

mf /m/cq "name=cq" "program=fsw" "dquota=4"
want "zone create /m/cq" "zone created 2 cq defined"
typewait "zone ls" 30
win "zone ls" | grep -q "^zone 2 cq root=/zonas/cq .* dquota=4$" || fail "zone ls cq sin dquota=4: $(win 'zone ls' | tr '\n' '|')"
want "zone destroy cq" "zone destroyed 2"
mf /m/cx "name=cx" "program=fsw" "dquota=x"
want "zone create /m/cx" "zone fail 80 dquota-invalida"
mf /m/c0 "name=c0" "program=fsw" "dquota=0"
want "zone create /m/c0" "zone fail 80 dquota-invalida"
want "fs scrub" "fs scrub ok bloques=[0-9]*"
typewait "echo apagar" 30
stop_qemu
echo "ok   (1) zone create con dquota=4 la toma (zone ls); dquota=x o 0: 80; fs scrub ok; QEMU apagado"

# ================= Arranque 2 =================
start_qemu
waitline "zone autoload ok cargadas=2 ya=0 rechazadas=6" 100
has "zone autoload zq loaded 1 autoboot=0" || fail "arranque 2 sin 'zone autoload zq loaded 1 autoboot=0'"
has "zone autoload old loaded 2 autoboot=0" || fail "arranque 2 sin 'zone autoload old loaded 2 autoboot=0'"
for b in "${BAD[@]}"; do
    set -- $b
    has "zone autoload $1 fail $2 $3" || fail "arranque 2 sin 'zone autoload $1 fail $2 $3'"
done
zq_ls | grep -q " niega=0 .* dquota=6$" || fail "zone ls zq tras reiniciar: $(zq_ls)"
want "zone dquota zq" "zone dquota zq usados=6 cuota=6"
want "zone dquota old" "zone dquota old usados=1 cuota=-"
typewait "fs stat" 50
inwin "fs stat" "fs stat zona zq bloques=6 cuota=6"
inwin "fs stat" "fs stat zona old bloques=1"
want "zone show zq" "zone show zq name=zq program=fsw mem=16 procs=2 cpu=- cputot=- syscalls=1,5,6,7 ip=- autoboot=0 dquota=6"
echo "ok   (2) al arrancar: zq vuelve con dquota=6 (zone ls, zone dquota, fs stat, zone show); old (manifiesto sin dquota) sin cuota; los 6 malos rechazados con su código"

zboot qbb
inwin "zone boot zq" "fsw q b w=-122 r=-7 ok=0"
zq_ls | grep -q " niega=1 .* dquota=6$" || fail "zone ls zq sin niega=1 (2): $(zq_ls)"
want "fs cat /zonas/zq/b" "fs fail 7"
want "fs cat /zonas/zq/a" "fs live $PZ"
want "fs scrub" "fs scrub ok bloques=[0-9]*"
echo "ok   (2) tras reiniciar la cuota se sigue aplicando: b da -122, niega=1, a intacto, fs scrub ok"

want "zone dquota zq 8" "zone dquota zq 8 ok"
zboot qbb
inwin "zone boot zq" "fsw q b w=0 r=48 ok=1"
want "fs cat /zonas/zq/b" "fs live $PB"
want "zone dquota zq" "zone dquota zq usados=8 cuota=8"
zboot qcc
inwin "zone boot zq" "fsw q c w=-122 r=-7 ok=0"
want "zone dquota zq 0" "zone dquota zq 0 ok"
zq_ls | grep -q " dquota=" && fail "con cuota 0 zone ls no debía mostrar dquota=: $(zq_ls)"
zboot qcc
inwin "zone boot zq" "fsw q c w=0 r=48 ok=1"
want "fs cat /zonas/zq/c" "fs live $PC"
want "zone dquota zq" "zone dquota zq usados=10 cuota=-"
typewait "fs stat" 50
inwin "fs stat" "fs stat zona zq bloques=10"
echo "ok   (2) cuota 8: b pasa (8/8) y se lee bien; c se niega; cuota 0 (sin tope): c pasa (10 bloques)"

want "zone save zq" "zone save zq ok autoboot=0 bytes=[0-9]*"
typewait "fs cat /etc/zonas/zq" 30
win "fs cat /etc/zonas/zq" | grep -q "dquota" && fail "sin cuota el manifiesto no debía llevar dquota: $(win 'fs cat /etc/zonas/zq' | tr '\n' '|')"
EXP=$(printf '%s\n' lzm=1 name=zq program=fsw mem=16 procs=2 cpu=- cputot=- syscalls=1,5,6,7 ip=- autoboot=0)
CRCK=$(printf '%s\n' "$EXP" | gzip -c | tail -c 8 | head -c 4 | od -An -tx4 | tr -d ' \n')
[ "$(win "fs cat /etc/zonas/zq" | sed '1s/^fs live //')" = "$(printf '%s\ncrc=%s' "$EXP" "$CRCK")" ] || fail "/etc/zonas/zq sin cuota no es el formato de antes: $(win 'fs cat /etc/zonas/zq' | tr '\n' '|')"
for b in "${BAD[@]}"; do
    set -- $b
    want "zone unsave $1" "zone unsave $1 ok"
done
want "fs scrub" "fs scrub ok bloques=[0-9]*"
typewait "echo vivo" 30
has "vivo" || fail "el shell no respondió"
echo "ok   (2) zone save sin cuota: el manifiesto es byte a byte el formato de antes (sin línea dquota, crc=$CRCK); fs scrub ok"
echo "PASS: qemu_zquota_test"
