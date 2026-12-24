#!/usr/bin/env bash
# ZONA-PERSIST-01: manifiestos de zona guardados en /etc/zonas entre reinicios
# (docs/zonas.md, «Persistencia de manifiestos»). Tres arranques de QEMU sobre
# el MISMO disco de datos:
#
#   Arranque 1 (disco en cero: el kernel no imprime nada de zonas al subir).
#       Zona pz con manifiesto (mem, procs, cpu, cputot, syscalls, ip, programa
#       zpget), un archivo f en su raíz, `zone save`, `zone autoboot pz on`,
#       `zone show` y `zone disk`. zpget corre en pz: leer o escribir
#       /etc/zonas/pz (absoluta o con ..) da -13, etc/zonas/pz relativa cae en
#       su raíz y da -7. base=/etc/zonas, /etc y etc dan 77. Bordes de los
#       comandos: 30, 50, 68, 63, 40. Se arman a mano manifiestos malos, cada uno
#       con su código: E/S (fs corrupt) 69, sin cabecera 70, versión 71,
#       truncado 72, CRC malo 73, nombre distinto 74 (CRC bueno), directorio 75,
#       syscall 23 y 24 con CRC bueno 49, autoboot=2 79. El CRC que calcula la
#       prueba (gzip) es el mismo que escribe el kernel. fs scrub ok y se apaga.
#   Arranque 2. El kernel carga solo: pz y qz loaded, los malos fail con su
#       código y sin zona; pz tiene autoboot=1 y arranca en segundo plano: zpget
#       lee f del arranque 1. `zone show` igual que antes del reinicio (cuota,
#       máscara, ip, programa); zone list, zone ls y la raíz intactos. `zone
#       load` no repite (ya=2); `zone destroy qz` + `zone load` la vuelve a
#       cargar con su mismo manifiesto. `fs snap` + `zone unsave qz` + `fs
#       rollback`: el manifiesto vuelve. `zone autoboot pz off`, se borran los
#       malos (zone unsave) y fs scrub ok.
#   Arranque 3. pz y qz se cargan con autoboot=0: ninguna arranca sola.
#
# La imagen de arranque se copia al directorio temporal; el disco de datos es nuevo.
# Uso: tests/qemu_zpersist_test.sh [imagen]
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

# El manifiesto de pz y el de los malos.
PZ_FIELDS=(name=pz program=zpget mem=12 procs=2 cpu=10 cputot=5000 syscalls=1,5,6,7,8 ip=10.0.2.31)
GOOD_BODY() { printf '%s\n' "lzm=1" "name=$1" "program=ztest" "mem=8" "procs=1" "cpu=-" "cputot=-" "syscalls=$2" "ip=-" "autoboot=$3"; }

# ================= Arranque 1 =================
start_qemu
tr -d '\r' < "$SERIAL" | grep -q "^zone autoload" && fail "disco en cero: el kernel no debía cargar zonas"
typewait "fs format" 50
want "zone plant" "zone plant ok"
want "zone pget" "zone pget plant ok"
typewait "fs mkdir /m" 30

# ---- comandos sin disco preparado / bordes ----
want "zone disk" "zone disk total=0"
want "zone load" "zone load ok cargadas=0 ya=0 rechazadas=0"
want "zone unsave pz" "zone fail 68 manifiesto-no-guardado"
want "zone unsave a.b" "zone fail 40 nombre-invalido"
want "zone save nada" "zone fail 30 zona-inexistente"
want "zone save" "zone fail 30 zona-inexistente"
want "zone save global" "zone fail 50 zona-sin-manifiesto"
want "zone create lz 4" "zone created 1"
want "zone save lz" "zone fail 50 zona-sin-manifiesto"
want "zone autoboot lz on" "zone fail 50 zona-sin-manifiesto"
want "zone destroy lz" "zone destroyed 1"
echo "ok   (1) bordes: zone disk/load sin /etc/zonas (total=0, cargadas=0); unsave inexistente 68, nombre inválido 40; save de zona inexistente 30, global y zona sin manifiesto 50"

# ---- pz: manifiesto, raíz, save, autoboot ----
mf /m/pz "${PZ_FIELDS[@]}"
want "zone create /m/pz" "zone created 1 pz defined"
want "fs write /zonas/pz/f hola-boot1" "fs write ok"
want "zone autoboot pz on" "zone fail 68 manifiesto-no-guardado"
typewait "zone save pz" 50
s=$(win "zone save pz" | sed -n 's/^zone save pz ok autoboot=0 bytes=\([0-9]*\)$/\1/p')
[ -n "$s" ] || fail "zone save pz: $(win 'zone save pz' | tr '\n' '|')"
typewait "fs cat /etc/zonas/pz" 30
CAT=$(win "fs cat /etc/zonas/pz" | sed '1s/^fs live //')
EXP=$(printf '%s\n' lzm=1 "${PZ_FIELDS[0]}" "${PZ_FIELDS[1]}" "${PZ_FIELDS[2]}" "${PZ_FIELDS[3]}" "${PZ_FIELDS[4]}" "${PZ_FIELDS[5]}" "${PZ_FIELDS[6]}" "${PZ_FIELDS[7]}" autoboot=0)
CRCK=$(printf '%s\n' "$EXP" | gzip -c | tail -c 8 | head -c 4 | od -An -tx4 | tr -d ' \n')
[ "$CAT" = "$(printf '%s\ncrc=%s' "$EXP" "$CRCK")" ] || fail "/etc/zonas/pz no es el esperado: [$(printf '%s' "$CAT" | tr '\n' '|')] crc=$CRCK"
[ "$s" = "$(( $(printf '%s\ncrc=%s\n' "$EXP" "$CRCK" | wc -c) ))" ] || fail "bytes=$s no calza con el archivo"
echo "ok   (1) zone save pz: /etc/zonas/pz = lzm=1, los 8 campos, autoboot=0 y crc=$CRCK (el mismo CRC que gzip), $s bytes"

want "zone autoboot pz on" "zone autoboot pz on ok"
want "zone autoboot pz quizas" "zone fail 63 modo-desconocido"
want "zone autoboot pz" "zone fail 63 modo-desconocido"
typewait "fs cat /etc/zonas/pz" 30
inwin "fs cat /etc/zonas/pz" "autoboot=1"
want "zone show pz" "zone show pz name=pz program=zpget mem=12 procs=2 cpu=10 cputot=5000 syscalls=1,5,6,7,8 ip=10.0.2.31 autoboot=1"
SHOW_PZ="zone show pz name=pz program=zpget mem=12 procs=2 cpu=10 cputot=5000 syscalls=1,5,6,7,8 ip=10.0.2.31 autoboot=1"
want "zone disk" "zone disk pz ok autoboot=1 definida"
inwin "zone disk" "zone disk total=1"
echo "ok   (1) zone autoboot pz on reescribe el manifiesto (autoboot=1); quizas o sin palabra: 63; zone show y zone disk lo reflejan"

# ---- una zona no global contra /etc/zonas ----
typewait "zone boot pz" 300
w=$(win "zone boot pz")
for l in "zone boot pz running" "zpget abs=-13" "zpget dots=-13" "zpget rel=-7" "zpget wabs=-13" "zpget wdots=-13" \
         "zpget f=10" "zpget dato=hola-boot1" "zpget w=0" "zpget lineas=8" "zone boot end pz estado=exited pag=0"; do
    printf '%s\n' "$w" | grep -qx -- "$l" || fail "zone boot pz sin '$l': $(printf '%s' "$w" | tr '\n' '|')"
done
printf '%s\n' "$w" | grep -q 'zone leak\|user killed' && fail "zone boot pz: fuga o proceso muerto"
want "fs cat /zonas/pz/g" "fs live ok"
typewait "fs cat /etc/zonas/pz" 30
inwin "fs cat /etc/zonas/pz" "autoboot=1"
inwin "fs cat /etc/zonas/pz" "name=pz"
want "zone disk" "zone disk pz ok autoboot=1 definida"
echo "ok   (1) pz (zpget): leer /etc/zonas/pz -13, ../../etc/zonas -13, etc/zonas/pz -7 (dentro de su raíz), escribir /etc/zonas/pz y ../../etc/zonas -13; lee f y escribe g en su raíz; el manifiesto sigue intacto"

mf /m/b1 "name=b1" "program=ztest" "base=/etc/zonas"
want "zone create /m/b1" "zone fail 77 base-protegida"
mf /m/b2 "name=b2" "program=ztest" "base=/etc"
want "zone create /m/b2" "zone fail 77 base-protegida"
mf /m/b3 "name=b3" "program=ztest" "base=etc/zonas/pz"
want "zone create /m/b3" "zone fail 77 base-protegida"
mf /m/b4 "name=b4" "program=ztest" "base=/etcx"
want "zone create /m/b4" "zone fail 56 base-invalida"
echo "ok   (1) base=/etc/zonas, /etc o etc/zonas/pz: 77 base-protegida (una zona no nace con copia de los manifiestos); /etcx sigue siendo 56"

# ---- qz (autoboot=0) e io (para el error de E/S) ----
mf /m/qz "name=qz" "program=ztest" "mem=8" "syscalls=1,5,6,7,8"
want "zone create /m/qz" "zone created 2 qz defined"
typewait "zone save qz" 50
inwin "zone save qz" "zone save qz ok autoboot=0 bytes=$(( $(printf '%s\n' lzm=1 name=qz program=ztest mem=8 procs=2 cpu=- cputot=- syscalls=1,5,6,7,8 ip=- autoboot=0 | wc -c) + 13 ))"
want "zone show qz" "zone show qz name=qz program=ztest mem=8 procs=2 cpu=- cputot=- syscalls=1,5,6,7,8 ip=- autoboot=0"
SHOW_QZ="zone show qz name=qz program=ztest mem=8 procs=2 cpu=- cputot=- syscalls=1,5,6,7,8 ip=- autoboot=0"
mf /m/io "name=io" "program=ztest"
want "zone create /m/io" "zone created 3 io defined"
want "zone save io" "zone save io ok autoboot=0 bytes=$(( $(printf '%s\n' lzm=1 name=io program=ztest mem=16 procs=2 cpu=- cputot=- syscalls=1,5,6,7,8 ip=- autoboot=0 | wc -c) + 13 ))"
want "zone destroy io" "zone destroyed 3"
want "fs scrub" "fs scrub ok bloques=[0-9]*"

# ---- manifiestos malos, uno por código ----
want "fs corrupt /etc/zonas/io" "fs corrupt armed"
mf /etc/zonas/mg "hola=1"
mf /etc/zonas/ve "lzm=2" "name=ve"
mf /etc/zonas/tr $(GOOD_BODY tr 1,5,6,7,8 0)
mf /etc/zonas/co $(GOOD_BODY co 1,5,6,7,8 0) "crc=00000000"
smf /etc/zonas/nm $(GOOD_BODY otra 1,5,6,7,8 0)
smf /etc/zonas/s23 $(GOOD_BODY s23 1,5,6,7,8,23 0)
smf /etc/zonas/s24 $(GOOD_BODY s24 1,5,24 0)
smf /etc/zonas/ab $(GOOD_BODY ab 1,5,6,7,8 2)
want "fs mkdir /etc/zonas/dd" "fs mkdir ok"
BAD=("io 69 manifiesto-error-es" "mg 70 manifiesto-sin-cabecera" "ve 71 manifiesto-version-desconocida"
     "tr 72 manifiesto-truncado" "co 73 manifiesto-corrupto" "nm 74 manifiesto-nombre-distinto"
     "s23 49 syscall-no-permitida" "s24 49 syscall-no-permitida" "ab 79 autoboot-invalido" "dd 75 manifiesto-no-es-archivo")
typewait "zone disk" 50
for b in "${BAD[@]}"; do
    set -- $b
    inwin "zone disk" "zone disk $1 fail $2 $3"
done
inwin "zone disk" "zone disk pz ok autoboot=1 definida"
inwin "zone disk" "zone disk qz ok autoboot=0 definida"
inwin "zone disk" "zone disk total=12"
want "zone unsave dd" "zone fail 75 manifiesto-no-es-archivo"
echo "ok   (1) zone disk: E/S 69, sin cabecera 70, versión 2 71, sin línea crc 72, CRC malo 73, nombre distinto (CRC bueno) 74, syscall 23 y 24 (CRC bueno) 49, autoboot=2 79, directorio 75"

typewait "zone list" 30
win "zone list" | grep -q "^zone list 1 pz estado=exited mem=0/12 .* cpu=10/20 ticks=[0-9]*/5000 prog=zpget ip=10.0.2.31$" || fail "zone list pz: $(win 'zone list' | tr '\n' '|')"
typewait "echo apagar" 30
stop_qemu
echo "ok   (1) primer arranque listo; QEMU apagado (el fs publica cada cambio con su superbloque)"

# ================= Arranque 2 =================
start_qemu
waitline "zone bg end pz estado=exited pag=0" 300
waitline "zone autoload ok cargadas=2 ya=0 rechazadas=10" 10
for l in "zone autoload pz loaded 1 autoboot=1" "zone autoload qz loaded 2 autoboot=0" "zone autoboot pz bg" \
         "zone boot pz running" "zpget abs=-13" "zpget dots=-13" "zpget rel=-7" "zpget wabs=-13" "zpget wdots=-13" \
         "zpget f=10" "zpget dato=hola-boot1" "zpget w=0" "zpget lineas=8"; do
    waitline "$l" 10
done
for b in "${BAD[@]}"; do
    set -- $b
    has "zone autoload $1 fail $2 $3" || fail "arranque 2 sin 'zone autoload $1 fail $2 $3'"
done
lacks "zone autoboot qz bg"
tr -d '\r' < "$SERIAL" | grep -q 'zone leak\|user killed' && fail "arranque 2: fuga o proceso muerto"
for i in $(seq 100); do tr -d '\r' < "$SERIAL" | grep -q "^zone bg fin " && break; sleep 0.1; done
echo "ok   (2) al arrancar: pz y qz cargadas desde /etc/zonas, 10 manifiestos malos rechazados con su código y sin zona; pz (autoboot=1) arranca sola en segundo plano y lee f del arranque 1"

want "zone show pz" "$SHOW_PZ"
want "zone show qz" "$SHOW_QZ"
typewait "zone list" 30
win "zone list" | grep -q "^zone list 1 pz estado=exited mem=0/12 .* cpu=10/20 ticks=[0-9]*/5000 prog=zpget ip=10.0.2.31$" || fail "zone list pz: $(win 'zone list' | tr '\n' '|')"
win "zone list" | grep -q "^zone list 2 qz estado=defined mem=0/8 max=0 cpu=0/20 ticks=0/- prog=ztest ip=-$" || fail "zone list qz: $(win 'zone list' | tr '\n' '|')"
win "zone list" | grep -q " io \| s23 \| s24 \| nm \| otra " && fail "zone list con una zona de un manifiesto malo: $(win 'zone list' | tr '\n' '|')"
typewait "zone ls" 30
win "zone ls" | grep -q "^zone 1 pz root=/zonas/pz cap=12 proc=0/2 " || fail "zone ls pz: $(win 'zone ls' | tr '\n' '|')"
want "fs cat /zonas/pz/f" "fs live hola-boot1"
echo "ok   (2) zone show pz/qz iguales a los del arranque 1 (cuota, procs, cpu, cputot, máscara, ip, programa, autoboot); zone list y zone ls; la raíz /zonas/pz sigue con f"

want "zone load" "zone load ok cargadas=0 ya=2 rechazadas=10"
inwin "zone load" "zone load pz skip ya-definida"
want "zone destroy qz" "zone destroyed 2"
want "zone load" "zone load qz loaded 2 autoboot=0"
inwin "zone load" "zone load ok cargadas=1 ya=1 rechazadas=10"
want "zone show qz" "$SHOW_QZ"
echo "ok   (2) zone load no repite las definidas (ya=2); zone destroy qz deja el manifiesto y zone load la vuelve a cargar igual"

want "fs snap s1" "fs snap ok"
want "zone unsave qz" "zone unsave qz ok"
typewait "zone disk" 50
win "zone disk" | grep -q "^zone disk qz " && fail "zone disk muestra qz tras unsave"
inwin "zone disk" "zone disk total=11"
want "zone unsave qz" "zone fail 68 manifiesto-no-guardado"
want "zone show qz" "$SHOW_QZ"
want "fs rollback s1" "fs rollback ok"
want "zone disk" "zone disk qz ok autoboot=0 definida"
want "fs snap rm s1" "fs snap rm ok"
echo "ok   (2) zone unsave qz borra solo el archivo (la zona sigue definida); otra vez: 68; fs rollback s1 devuelve el manifiesto"

typewait "zone boot pz" 300
w=$(win "zone boot pz")
printf '%s\n' "$w" | grep -qx "zpget dato=hola-boot1" || fail "zone boot pz (2): $(printf '%s' "$w" | tr '\n' '|')"
printf '%s\n' "$w" | grep -qx "zone boot end pz estado=exited pag=0" || fail "zone boot pz (2): $(printf '%s' "$w" | tr '\n' '|')"
want "zone autoboot pz off" "zone autoboot pz off ok"
typewait "fs cat /etc/zonas/pz" 30
inwin "fs cat /etc/zonas/pz" "autoboot=0"
for b in "${BAD[@]}"; do
    set -- $b
    [ "$1" = dd ] && continue
    want "zone unsave $1" "zone unsave $1 ok"
done
want "fs rm /etc/zonas/dd" "fs rm ok"
typewait "zone disk" 50
inwin "zone disk" "zone disk pz ok autoboot=0 definida"
inwin "zone disk" "zone disk qz ok autoboot=0 definida"
inwin "zone disk" "zone disk total=2"
want "fs scrub" "fs scrub ok bloques=[0-9]*"
typewait "echo apagar" 30
stop_qemu
echo "ok   (2) pz vuelve a arrancar a mano; zone autoboot pz off; los malos se borran con zone unsave; fs scrub ok"

# ================= Arranque 3 =================
start_qemu
waitline "zone autoload ok cargadas=2 ya=0 rechazadas=0" 50
has "zone autoload pz loaded 1 autoboot=0" || fail "arranque 3 sin 'zone autoload pz loaded 1 autoboot=0'"
lacks "zone autoboot pz bg"
lacks "zone boot pz running"
want "zone show pz" "${SHOW_PZ/autoboot=1/autoboot=0}"
typewait "zone list" 30
win "zone list" | grep -q "^zone list 1 pz estado=defined mem=0/12 max=0 cpu=10/20 ticks=0/5000 prog=zpget ip=10.0.2.31$" || fail "zone list pz (3): $(win 'zone list' | tr '\n' '|')"
typewait "echo vivo" 30
has "vivo" || fail "el shell no respondió"
echo "ok   (3) con autoboot=0 pz se carga defined y no arranca; shell vivo"
echo "PASS: qemu_zpersist_test"
