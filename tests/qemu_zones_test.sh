#!/usr/bin/env bash
# ZONAS-01: zonas con manifiesto (docs/zonas.md, «Zonas con manifiesto»).
#
#   (a) manifiesto en el disco (`fs append`, una clave por línea), `zone create
#       <manifiesto>` deja la zona defined, `zone boot` la corre (running) y al
#       terminar queda exited; `zone list` muestra estado, memoria y ticks.
#   (b) raíz propia: ztest escribe en /zonas/<zona>, una ruta afuera da -13 y un
#       archivo que no existe -7 (zone fs denied); `base=` clona un directorio
#       sin copiar bloques (mismo inodo) y lo que la zona cambia no toca la base.
#   (c) memoria: ztest pide páginas pasado `mem=12` y recibe -42 (zone quota
#       ok/hold), max=12; CPU: parcpu con `cputot=30` queda cpu-stopped (no
#       exited) con 30..35 ticks, y `zone boot` la reanuda con el contador en 0.
#       halt: zctl (zona global, syscall 32) arranca hz, ve running, recibe -44
#       al arrancarla otra vez, la detiene (halted, pag=0), recibe -45 al
#       detenerla de nuevo y la vuelve a arrancar.
#   (e) error ≠ denegación ≠ inexistente: cada borde con su `zone fail <n>
#       <nombre>`: zona y manifiesto inexistentes, manifiesto ilegible y largo,
#       línea sin '=', clave desconocida y repetida, valor no numérico, falta
#       name y program, nombre de 8 (sí) y 9 (no), duplicado, mem 0 / 4096 /
#       4097 / 20 cifras, cpu 0 / 21, cputot 0 / 100001, syscalls 9, 32 y vacía,
#       ip, programa con '/', base inexistente, zona sin manifiesto, halt de una
#       zona que no corre, programa inexistente, mem que no alcanza, `zone exec`
#       sobre una zona con manifiesto y sin ranuras.
# La imagen de arranque se copia al directorio temporal; el disco de datos es nuevo.
# Uso: tests/qemu_zones_test.sh [imagen]
# Necesita: qemu-system-x86_64, socat.
set -u
IMAGE=${1:-build/lapageriaos.img}
DATA_SRC=$(dirname "$IMAGE")/data.img
if [ ! -f "$DATA_SRC" ]; then echo "FAIL: no data image $DATA_SRC"; exit 1; fi
SOCAT=$(command -v socat) || { echo "FAIL: falta socat"; exit 1; }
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
has() { tr -d '\r' < "$SERIAL" | grep -qx "$1"; }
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
    win "$1" | grep -qx "$2" || fail "'$1' debía dar '$2': $(win "$1" | tr '\n' '|')"
}
# mf <archivo> <línea>...: escribe un manifiesto nuevo, una línea por `fs append`.
mf() {
    local f=$1 l
    shift
    typewait "fs rm $f" 30
    for l in "$@"; do
        typewait "fs append $f $l" 30
        win "fs append $f $l" | grep -qx 'fs append ok' || fail "fs append $f $l: $(win "fs append $f $l" | tr '\n' '|')"
    done
}
# bad <archivo> <código> <nombre> <línea>...: manifiesto que zone create rechaza.
bad() {
    local f=$1 code=$2 slug=$3
    shift 3
    mf "$f" "$@"
    want "zone create $f" "zone fail $code $slug"
}
# Línea `zone list` de la zona $1.
zl() { typewait "zone list" 30; win "zone list" | grep "^zone list [0-9]* $1 "; }

start_qemu
for _ in $(seq 150); do grep -q "lapageria> " "$SERIAL" 2>/dev/null && break; sleep 0.2; done
grep -q "lapageria> " "$SERIAL" || fail "no shell prompt"

typewait "fs format" 50
want "zone plant" "zone plant ok"
want "zone parcpu" "zone parcpu plant ok"
typewait "fs mkdir /m" 30

# ---- (a) manifiesto, fs append ----
mf /m/mq "name=mq" "program=ztest" "mem=12"
want "fs cat /m/mq" "fs live name=mq"
want "zone create /m/mq" "zone created 1 mq defined"
zl mq | grep -qx "zone list 1 mq estado=defined mem=0/12 max=0 cpu=0/20 ticks=0/- prog=ztest ip=-" || fail "zone list mq defined: $(zl mq)"
echo "ok   (a) manifiesto de 3 líneas con fs append; zone create /m/mq: zone created 1 mq defined; zone list: estado=defined mem=0/12 prog=ztest ip=-"

# ---- (b) y (c) memoria: ztest en mq ----
typewait "zone boot mq" 300
w=$(win "zone boot mq")
for l in "zone boot mq running" "zone fs ok" "zone fs denied" "zone fs denied create" "zone syscall denied" \
         "zone syscall flood denied" "zone quota ok" "zone quota hold" "zone escape denied" "zone boot end mq estado=exited pag=0"; do
    printf '%s\n' "$w" | grep -qx "$l" || fail "zone boot mq sin '$l': $(printf '%s' "$w" | tr '\n' '|')"
done
printf '%s\n' "$w" | grep -q 'zone leak\|user killed' && fail "zone boot mq: fuga o proceso muerto"
want "fs cat /zonas/mq/n" "fs live Z"
want "fs cat n" "fs fail 7"
zl mq | grep -q "^zone list 1 mq estado=exited mem=0/12 max=12 " || fail "zone list mq tras boot: $(zl mq)"
echo "ok   (b) raíz: ztest escribe /zonas/mq/n, ../c y 12 rutas más dan -13 (zone fs denied/create), c da -7; n no está en la raíz global"
echo "ok   (c) memoria: pasar mem=12 da -42 (zone quota ok) y 40 pedidos más también (hold); max=12, mem=0/12 al terminar; estado exited"

# ---- (b) raíz clonada de una base ----
typewait "fs mkdir /img" 30
typewait "fs write /img/q k9" 30
mf /m/hog "name=hog" "program=parcpu" "mem=16" "cpu=10" "cputot=30" "syscalls=1,4,5,6,7,8,25,28" "base=/img"
want "zone create /m/hog" "zone created 2 hog defined"
want "fs cat /zonas/hog/q" "fs live k9"
typewait "fs stat /img/q" 30
typewait "fs stat /zonas/hog/q" 30
ib=$(win "fs stat /img/q" | sed -n 's/.* ino=\([0-9]*\) .*/\1/p')
ic=$(win "fs stat /zonas/hog/q" | sed -n 's/.* ino=\([0-9]*\) .*/\1/p')
[ -n "$ib" ] && [ "$ib" = "$ic" ] || fail "base: /img/q ino=[$ib] y /zonas/hog/q ino=[$ic] debían ser el mismo"
want "zone create /m/hog" "zone fail 41 nombre-duplicado"
echo "ok   (b) base=/img: /zonas/hog nace como clon (q con el mismo inodo $ib, sin copiar bloques)"

# ---- (c) CPU: tope total ----
typewait "zone boot hog" 600
w=$(win "zone boot hog")
printf '%s\n' "$w" | grep -qx "zone boot end hog estado=cpu-stopped pag=0" || fail "zone boot hog: $(printf '%s' "$w" | tr '\n' '|')"
st=$(printf '%s\n' "$w" | sed -n 's/^zone cpu-stopped hog pid=1 ticks=\([0-9]*\)\/30$/\1/p')
[ -n "$st" ] || fail "zone boot hog sin 'zone cpu-stopped hog pid=1 ticks=N/30': $(printf '%s' "$w" | tr '\n' '|')"
[ "$st" -ge 30 ] && [ "$st" -le 35 ] || fail "cpu-stopped con $st ticks; esperaba de 30 a 35"
printf '%s\n' "$w" | grep -q 'zone leak\|user killed' && fail "zone boot hog: fuga o fallo"
zl hog | grep -qx "zone list 2 hog estado=cpu-stopped mem=0/16 max=[0-9]* cpu=10/20 ticks=$st/30 prog=parcpu ip=-" || fail "zone list hog: $(zl hog)"
echo "ok   (c) CPU: parcpu en hog (cpu=10, cputot=30) pide 90 ticks y el kernel la detiene en $st: estado cpu-stopped, mem=0/16"
want "zone halt hog" "zone fail 45 zona-no-corre"
typewait "fs write /zonas/hog/q y" 30
want "fs cat /img/q" "fs live k9"
typewait "zone boot hog" 300
w=$(win "zone boot hog")
printf '%s\n' "$w" | grep -qx "zone boot end hog estado=exited pag=0" || fail "reanudar hog: $(printf '%s' "$w" | tr '\n' '|')"
t2=$(zl hog | sed -n 's/.* ticks=\([0-9]*\)\/30 .*/\1/p')
[ -n "$t2" ] && [ "$t2" -lt 30 ] || fail "reanudar hog: ticks=[$t2], el contador debía empezar en 0"
echo "ok   (c) zone boot reanuda una zona cpu-stopped con el contador en 0 (q=y: sale sola, exited, ticks=$t2/30); /img/q sigue en k9 (copy-on-write)"

# ---- (e) bordes, uno por código ----
want "zone boot nada" "zone fail 30 zona-inexistente"
want "zone halt nada" "zone fail 30 zona-inexistente"
want "zone boot" "zone fail 30 zona-inexistente"
want "zone create /m/nada" "zone fail 31 manifiesto-inexistente"
want "zone create /nada/x" "zone fail 31 manifiesto-inexistente"
want "zone create /m" "zone fail 32 manifiesto-ilegible"
bad /m/k 35 clave-desconocida "name=k1" "program=ztest" "color=rojo"
bad /m/s 34 linea-sin-igual "name=s1" "programztest"
bad /m/n 37 valor-no-numerico "name=n1" "program=ztest" "mem=abc"
bad /m/n2 37 valor-no-numerico "name=n2" "program=ztest" "mem=-1"
bad /m/nn 38 falta-name "program=ztest" "mem=4"
bad /m/np 39 falta-program "name=np" "mem=4"
bad /m/dk 36 clave-repetida "name=dk" "program=ztest" "mem=4" "mem=5"
bad /m/n9 40 nombre-invalido "name=abcdefghi" "program=ztest"
bad /m/nx 40 nombre-invalido "name=a.b" "program=ztest"
bad /m/m0 42 limite-cero "name=m0" "program=ztest" "mem=0"
bad /m/m4 43 limite-enorme "name=m4" "program=ztest" "mem=4097"
bad /m/mh 43 limite-enorme "name=mh" "program=ztest" "mem=99999999999999999999"
bad /m/c0 42 limite-cero "name=c0" "program=ztest" "cpu=0"
bad /m/c21 43 limite-enorme "name=c21" "program=ztest" "cpu=21"
bad /m/t0 42 limite-cero "name=t0" "program=ztest" "cputot=0"
bad /m/th 43 limite-enorme "name=th" "program=ztest" "cputot=100001"
bad /m/s9 49 syscall-no-permitida "name=s9" "program=ztest" "syscalls=1,5,9"
bad /m/s32 49 syscall-no-permitida "name=s32" "program=ztest" "syscalls=1,32"
bad /m/se 37 valor-no-numerico "name=se" "program=ztest" "syscalls=1,,5"
bad /m/ip 60 ip-mal-formada "name=ip" "program=ztest" "ip=10.0.2"
bad /m/pb 47 programa-invalido "name=pb" "program=a/b"
bad /m/bn 56 base-invalida "name=bn" "program=ztest" "base=/nada"
mf /m/big "x=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" "x=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" \
    "x=ccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc" "x=ddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd" \
    "x=eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee"
want "zone create /m/big" "zone fail 33 manifiesto-largo"
echo "ok   (e) manifiesto: inexistente 31, ilegible 32, largo 33, sin '=' 34, clave desconocida 35 y repetida 36, no numérico 37 (abc, -1, lista vacía), falta name 38 y program 39"
echo "ok   (e) límites: nombre de 9 o con '.' 40; mem 0 / cpu 0 / cputot 0 dan 42; mem 4097 / 20 cifras, cpu 21, cputot 100001 dan 43; syscall 9 o 32 da 49; ip=10.0.2 da 60 (el 48 quedó retirado, ZONAS-IP); programa con '/' 47; base inexistente 56"

mf /m/n8 "name=abcdefgh" "program=ztest" "mem=4096"
want "zone create /m/n8" "zone created 3 abcdefgh defined"
zl abcdefgh | grep -q "^zone list 3 abcdefgh estado=defined mem=0/4096 " || fail "zone list abcdefgh: $(zl abcdefgh)"
want "zone create /m/n8" "zone fail 41 nombre-duplicado"
want "zone halt abcdefgh" "zone fail 45 zona-no-corre"
echo "ok   (e) nombre de 8 y mem=4096 (el máximo) se aceptan; otra vez: 41 nombre-duplicado; halt de una zona defined: 45"

want "zone create lz 4" "zone created 4"
want "zone boot lz" "zone fail 50 zona-sin-manifiesto"
want "zone halt global" "zone fail 50 zona-sin-manifiesto"
want "zone boot global" "zone fail 50 zona-sin-manifiesto"
mf /m/pn "name=pn" "program=noexiste"
want "zone create /m/pn" "zone created 5 pn defined"
want "zone boot pn" "zone fail 51 programa-inexistente"
mf /m/m1 "name=m1" "program=ztest" "mem=1"
want "zone create /m/m1" "zone created 6 m1 defined"
want "zone boot m1" "zone fail 55 sin-memoria"
zl m1 | grep -q "^zone list 6 m1 estado=defined mem=0/1 " || fail "zone list m1 tras el boot que no cupo: $(zl m1)"
want "zone exec m1 ztest" "zone fail 59 zona-con-manifiesto"
want "zone cpu hog" "zone cpu hog quota=10/20 tot=$t2 cont=0 thr=0 idle=0 solo=$t2"
echo "ok   (e) sin manifiesto (lz, global) 50; programa inexistente 51; mem=1 no alcanza para armar el proceso 55 y la zona sigue defined; zone exec sobre una zona con manifiesto 59"

# ---- (c) halt y boot de una zona activa: zctl, syscall 32 desde la global ----
want "zone ctl" "zone ctl plant ok"
mf /m/hz "name=hz" "program=parcpu" "mem=16" "syscalls=1,4,5,6,7,8,25,28" "base=/img"
want "zone create /m/hz" "zone created 7 hz defined"
typewait "exec zctl" 600
w=$(win "exec zctl")
for l in "zctl st0=1" "zctl boot=0" "zctl st1=2" "zctl boot2=-44" "zctl halt=0" "zone halted hz pag=0" "zctl st2=4" \
         "zctl halt2=-45" "zctl nohalt=-30" "zctl noboot=-30" "zctl glob=-50" "zctl legacy=-50" "zctl op=-22" \
         "zctl reboot=0" "zctl lineas=13" "exec ok"; do
    printf '%s\n' "$w" | grep -qx "$l" || fail "exec zctl sin '$l': $(printf '%s' "$w" | tr '\n' '|')"
done
[ "$(printf '%s\n' "$w" | grep -c '^zone boot hz running$')" = 2 ] || fail "exec zctl: hz debía arrancar dos veces: $(printf '%s' "$w" | tr '\n' '|')"
printf '%s\n' "$w" | grep -q 'user killed\|zone leak' && fail "exec zctl: fallo"
zl hz | grep -q "^zone list 7 hz estado=exited mem=0/16 " || fail "zone list hz tras zctl: $(zl hz)"
echo "ok   (c) halt: zctl arranca hz (running), boot otra vez -44, halt 0 (halted, pag=0), halt otra vez -45, nada -30, global y lz -50, op 9 -22; reboot 0 y hz termina sola (exited)"

# ---- (e) sin ranuras ----
mf /m/x9 "name=x9" "program=ztest"
want "zone create /m/x9" "zone fail 46 sin-ranuras"
want "zone destroy abcdefgh" "zone destroyed 3"
want "zone create /m/x9" "zone created 3 x9 defined"
echo "ok   (e) 8 ranuras ocupadas: 46 sin-ranuras; destroy libera la ranura y el mismo manifiesto entra"

typewait "zone list" 30
win "zone list" | grep -qx "zone list 0 global estado=global mem=0/32768 max=0 cpu=0/20 ticks=[0-9]*/- prog=- ip=10.0.2.15" || fail "zone list global: $(win 'zone list' | tr '\n' '|')"
win "zone list" | grep -q "^zone list 4 lz estado=sin-manifiesto mem=0/4 .* prog=- ip=-$" || fail "zone list lz: $(win 'zone list' | tr '\n' '|')"
typewait "echo vivo" 30
has "vivo" || fail "el shell no respondió"
echo "ok   zone list: global y zonas sin manifiesto con su estado; shell vivo"
echo "PASS: qemu_zones_test"
