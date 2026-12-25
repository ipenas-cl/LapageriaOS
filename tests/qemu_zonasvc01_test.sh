#!/usr/bin/env bash
# ZONA-SVC-01: varios servicios (programas) por zona con manifiesto, hasta 4
# (docs/zonas.md «Varios servicios por zona»). Dos arranques de QEMU sobre el
# MISMO disco de datos. Sin programas nuevos: gasta (no termina), hola y zpget
# (exit 0) y falla (muere por un #PF de anillo 3), de src/user/ y escritos por
# `fork plant`, `exec plant` y `zone pget`; gastb y fallb son copias (`fs cp`)
# para tener dos programas distintos del mismo tipo.
#
#   Arranque 1.
#   (f) Compatibilidad: u (solo program=hola) se crea, corre y se guarda igual
#       que antes: `zone stat`, `zone show` y /etc/zonas/u byte a byte (con su
#       CRC calculado aquí), sin svcs= ni service=; `zone svc list u` da su
#       único servicio.
#   (m) Manifiestos de `zone create` con service=: program= repetido (antes o
#       después) 93, service= repetido 93, nombre con '/' o vacío 47, un cuarto
#       extra 92; m = gasta + gastb se crea con 2 servicios.
#   (a) `zone svc add|list|del` sobre m: alta, listado y baja.
#   (b) Códigos: inexistente 30, global 90, sin manifiesto 50, duplicado 93,
#       cupo lleno 92, borrar uno que no está 94, borrar el último 95, nombre
#       inválido 47 (con '/', vacío, de 16 bytes), subcomando 97, en marcha 91.
#   (c) `zone boot m bg`: gasta y gastb corren a la vez en m (dos líneas `ps`
#       con la zona de m, `zone svc list` con los dos running, `zone stat` con
#       proc=2 svcs=2 vivos=2, `zone ls` proc=2/3); en marcha, add y del 91.
#   (e) `zone halt m` retira los dos procesos: `zone bg end m estado=halted
#       pag=0`, `zone bg fin` sin fuga, `fork free` igual que antes, `ps` sin
#       procesos de m, vivos=0.
#   (q) Cuotas: cputot= de la zona c retira a sus dos servicios
#       (cpu-stopped); un arranque que no puede armar todos (procs=1: 96;
#       segundo programa inexistente: 51; mem= que alcanza para uno solo: 55)
#       no deja procesos ni marcos (`ps`, `fork free`, zone stat proc=0).
#   (s) Primer plano y SMF-01: r = hola + zpget corre los dos (`exit pid=1` y
#       `exit pid=2`) y termina exited; f2 = falla + fallb con on-failure 1: los
#       dos fallan, la zona se reinicia una vez relanzando los dos (4 `falla
#       va`) y queda en maintenance.
#   (d) `zone save m` (autoboot on) escribe service=gastb al final, dentro del
#       CRC (byte a byte); manifiestos guardados a mano: service= repetido 93,
#       cuatro extra 92, nombre malo 47, fuera de orden 73, uno bueno carga.
#   (g) Arranque 2. autoload: m arranca sola en segundo plano con sus dos
#       servicios (svcs=2), `zone svc list m` los da running; `zone show m` con
#       service=gastb; sg (a mano) con sus dos servicios; u igual que antes;
#       `zone halt m` sin fuga.
#
# La imagen de arranque se copia al directorio temporal; el disco de datos es nuevo.
# Uso: tests/qemu_zonasvc01_test.sh [imagen]
# Necesita: qemu-system-x86_64, socat, gzip, od.
set -u
IMAGE=${1:-build/lapageriaos.img}
command -v socat >/dev/null || { echo "FAIL: falta socat"; exit 1; }
command -v gzip >/dev/null || { echo "FAIL: falta gzip"; exit 1; }
[ -f "$IMAGE" ] || { echo "FAIL: no existe la imagen $IMAGE"; exit 1; }
TMP=$(mktemp -d); MON=$TMP/mon.sock; SERIAL=$TMP/serial.log
DATA=$TMP/data.img
BOOT=$TMP/boot.img
cp "$IMAGE" "$BOOT"
QPID=""
dd if=/dev/zero of="$DATA" bs=512 count=2048 status=none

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
        case "$c" in " ") k=spc ;; "-") k=minus ;; "_") k=shift-minus ;; "/") k=slash ;; ".") k=dot ;; "=") k=equal ;; ",") k=comma ;; *) k=$c ;; esac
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
clean() { tr -d '\r' < "$SERIAL"; }
has() { clean | grep -qx -- "$1"; }
# Salida de la última corrida del comando $1 (hasta el prompt siguiente).
win() {
    clean | awk -v c="lapageria> $1" '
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
waitline() {
    local i
    for i in $(seq "$2"); do has "$1" && return 0; sleep 0.1; done
    fail "no salió '$1'"
}
# Líneas del manifiesto guardado $1 (de lzm=1 a crc=) según `fs cat`.
saved() {
    typewait "fs cat /etc/zonas/$1" 30
    win "fs cat /etc/zonas/$1" | sed 's/^fs live //' | sed -n '/^lzm=1$/,/^crc=/p'
}
# El manifiesto guardado esperado: las líneas $@ y su crc.
expect_saved() { printf '%s\n' "$@" "crc=$(crc "$@")"; }
# Marcos libres del PMM (`fork free`; solo sin zonas en segundo plano).
pfree() {
    typewait "fork free" 50
    win "fork free" | sed -n 's/^fork pmm free=\([0-9][0-9]*\)$/\1/p' | tail -1
}
# Líneas de `ps` de la zona $1.
psz() { typewait "ps" 30; win "ps" | grep "^ps [0-9]* pid=[0-9]* zona=$1 " || true; }
zls() { typewait "zone ls" 30; win "zone ls" | grep "^zone [0-9]* $1 root="; }
# Ranura de una zona recién creada con `zone create <manifiesto>`.
created() {
    typewait "zone create $1" 50
    local l
    l=$(win "zone create $1" | grep "^zone created [0-9]* $2 defined$") || fail "zone create $1: $(win "zone create $1" | tr '\n' '|')"
    echo "$l" | awk '{ print $3 }'
}
# Espera a que la salida de una zona en segundo plano deje de llegar y manda
# una línea vacía: el shell vuelve a mostrar el prompt (shell_reprompt) antes
# del comando siguiente, y typewait no cuenta ese prompt como el del comando.
quiet() {
    local i a b
    for i in $(seq 50); do
        a=$(wc -c < "$SERIAL")
        sleep 0.3
        b=$(wc -c < "$SERIAL")
        [ "$a" = "$b" ] && return 0
    done
    fail "la consola no se calmó"
}
settle() {
    quiet
    mon "sendkey ret"
    quiet
    clean | tail -c 11 | grep -q "lapageria> " || fail "sin prompt tras la línea vacía"
}
# ngasta <n>: espera n líneas `gasta` en toda la corrida y que se calme.
ngasta() {
    local i
    for i in $(seq 150); do [ "$(clean | grep -cx gasta)" -ge "$1" ] && break; sleep 0.1; done
    [ "$(clean | grep -cx gasta)" = "$1" ] || fail "esperaba $1 líneas gasta: $(clean | grep -cx gasta)"
    settle
}
BODY() { printf '%s\n' "lzm=1" "name=$1" "program=zpget" "mem=16" "procs=2" "cpu=-" "cputot=-" "syscalls=1,5,6,7,8" "ip=-" "autoboot=0"; }

# ================= Arranque 1 =================
start_qemu
typewait "fs format" 50
want "fork plant" "fork plant ok" 600
want "exec plant" "exec plant ok" 100
want "zone pget" "zone pget plant ok" 100
want "fs cp gasta gastb" "fs cp ok" 100
want "fs cp falla fallb" "fs cp ok" 100
typewait "fs mkdir /m" 30

# (f) compatibilidad: una zona de un solo programa
mf /m/u "name=u" "program=hola"
ZU=$(created /m/u u)
want "zone svc list u" "zone svc u 0 hola pid=- estado=stopped"
inwin "zone svc list u" "zone svc u total=1/4 vivos=0"
[ "$(win 'zone svc list u' | wc -l | tr -d ' ')" = 2 ] || fail "zone svc list u: $(win 'zone svc list u' | tr '\n' '|')"
typewait "zone boot u" 300
inwin "zone boot u" "desde disco"
inwin "zone boot u" "zone boot end u estado=exited pag=0"
win "zone boot u" | grep -q "svcs=" && fail "zone boot u (un programa) no debía decir svcs="
win "zone boot u" | grep -q "zone leak" && fail "zone boot u: zone leak"
want "zone stat u" "zone stat u estado=exited restart=never restarts=0/3 last_exit=0 halt=0 pend=0 proc=0"
want "zone show u" "zone show u name=u program=hola mem=16 procs=2 cpu=- cputot=- syscalls=1,5,6,7,8 ip=- autoboot=0"
want "zone save u" "zone save u ok autoboot=0 bytes=[0-9]*"
U_LINES=("lzm=1" "name=u" "program=hola" "mem=16" "procs=2" "cpu=-" "cputot=-" "syscalls=1,5,6,7,8" "ip=-" "autoboot=0")
[ "$(saved u)" = "$(expect_saved "${U_LINES[@]}")" ] || fail "/etc/zonas/u no es el de antes: $(saved u | tr '\n' '|')"
UB=$(win "zone save u" | sed -n 's/.* bytes=//p')
[ "$UB" = "$(expect_saved "${U_LINES[@]}" | wc -c | tr -d ' ')" ] || fail "zone save u: bytes=$UB"
echo "ok   (f) zona de un programa (u): svc list con su único servicio, zone boot/stat/show como antes, /etc/zonas/u byte a byte ($UB bytes, sin service=)"

# (m) manifiestos de zone create con service=
mf /m/d1 "name=d1" "program=hola" "service=hola"
want "zone create /m/d1" "zone fail 93 servicio-duplicado"
mf /m/d2 "name=d2" "service=hola" "program=hola"
want "zone create /m/d2" "zone fail 93 servicio-duplicado"
mf /m/d3 "name=d3" "program=hola" "service=gasta" "service=gasta"
want "zone create /m/d3" "zone fail 93 servicio-duplicado"
mf /m/d4 "name=d4" "program=hola" "service=a/b"
want "zone create /m/d4" "zone fail 47 programa-invalido"
mf /m/d5 "name=d5" "program=hola" "service="
want "zone create /m/d5" "zone fail 47 programa-invalido"
mf /m/d6 "name=d6" "program=hola" "service=gasta" "service=gastb" "service=zpget" "service=falla"
want "zone create /m/d6" "zone fail 92 servicios-llenos"
mf /m/m "name=m" "program=gasta" "service=gastb" "mem=32" "procs=3"
ZM=$(created /m/m m)
want "zone svc list m" "zone svc m 0 gasta pid=- estado=stopped"
inwin "zone svc list m" "zone svc m 1 gastb pid=- estado=stopped"
inwin "zone svc list m" "zone svc m total=2/4 vivos=0"
want "zone show m" "zone show m name=m program=gasta mem=32 procs=3 cpu=- cputot=- syscalls=1,5,6,7,8 ip=- autoboot=0 service=gastb"
echo "ok   (m) zone create: program= repetido en service= (antes o después) 93, service= repetido 93, '/' o vacío 47, cuarto extra 92; m = gasta + gastb (svc list, zone show con service=gastb)"

# (a) alta, listado y baja
want "zone svc add m hola" "zone svc add m hola ok total=3"
want "zone svc list m" "zone svc m 2 hola pid=- estado=stopped"
inwin "zone svc list m" "zone svc m total=3/4 vivos=0"
want "zone svc add m zpget" "zone svc add m zpget ok total=4"
want "zone svc del m hola" "zone svc del m hola ok total=3"
want "zone svc list m" "zone svc m 2 zpget pid=- estado=stopped"
win "zone svc list m" | grep -q " hola " && fail "hola seguía en m tras zone svc del"
want "zone svc del m zpget" "zone svc del m zpget ok total=2"
want "zone svc list m" "zone svc m total=2/4 vivos=0"
echo "ok   (a) zone svc add/list/del: alta al final, baja corre los siguientes"

# (b) códigos
want "zone svc add nada hola" "zone fail 30 zona-inexistente"
want "zone svc list nada" "zone fail 30 zona-inexistente"
want "zone svc add" "zone fail 30 zona-inexistente"
want "zone svc add global hola" "zone fail 90 servicios-de-la-global"
want "zone svc list global" "zone fail 90 servicios-de-la-global"
want "zone create s 8" "zone created [0-9]* *"
want "zone svc add s hola" "zone fail 50 zona-sin-manifiesto"
want "zone svc list s" "zone fail 50 zona-sin-manifiesto"
want "zone destroy s" "zone destroyed [0-9]*"
want "zone svc add m gasta" "zone fail 93 servicio-duplicado"
want "zone svc add m gastb" "zone fail 93 servicio-duplicado"
want "zone svc add m hola" "zone svc add m hola ok total=3"
want "zone svc add m zpget" "zone svc add m zpget ok total=4"
want "zone svc add m falla" "zone fail 92 servicios-llenos"
want "zone svc add m hola" "zone fail 93 servicio-duplicado"
want "zone svc del m hola" "zone svc del m hola ok total=3"
want "zone svc del m zpget" "zone svc del m zpget ok total=2"
want "zone svc del m falla" "zone fail 94 servicio-inexistente"
want "zone svc del u falla" "zone fail 94 servicio-inexistente"
want "zone svc del u hola" "zone fail 95 servicio-unico"
want "zone svc add m a/b" "zone fail 47 programa-invalido"
want "zone svc add m" "zone fail 47 programa-invalido"
want "zone svc add m abcdefghijklmnop" "zone fail 47 programa-invalido"
want "zone svc del m a/b" "zone fail 47 programa-invalido"
want "zone svc foo m" "zone fail 97 svc-subcomando-invalido"
want "zone svc" "zone fail 97 svc-subcomando-invalido"
want "zone svc add m hola zpget" "zone fail 97 svc-subcomando-invalido"
want "zone svc list m" "zone svc m total=2/4 vivos=0"
echo "ok   (b) códigos: inexistente 30, global 90, sin manifiesto 50, duplicado 93, cupo 92, del inexistente 94, del del único 95, inválido 47, subcomando 97"

# (c) varios servicios a la vez
F0=$(pfree)
[ -n "$F0" ] || fail "fork free no dio el pool"
want "zone boot m bg" "zone boot bg m pid=1 svcs=2 pids=1,2" 100
ngasta 2
typewait "spin 30" 200
PS=$(psz "$ZM")
[ "$(printf '%s\n' "$PS" | grep -c '^ps ')" = 2 ] || fail "ps: tenía que haber 2 procesos de m: $(printf '%s' "$PS" | tr '\n' '|')"
printf '%s\n' "$PS" | grep -q "^ps 0 pid=1 zona=$ZM estado=\(listo\|corre\) " || fail "ps sin pid=1 en m: $PS"
printf '%s\n' "$PS" | grep -q "^ps 1 pid=2 zona=$ZM estado=\(listo\|corre\) " || fail "ps sin pid=2 en m: $PS"
want "zone svc list m" "zone svc m 0 gasta pid=1 estado=running"
inwin "zone svc list m" "zone svc m 1 gastb pid=2 estado=running"
inwin "zone svc list m" "zone svc m total=2/4 vivos=2"
want "zone stat m" "zone stat m estado=running restart=never restarts=0/3 last_exit=- halt=0 pend=0 proc=2 svcs=2 vivos=2"
zls m | grep -q " proc=2/3 " || fail "zone ls m sin proc=2/3: $(zls m)"
MP=$(zls m | sed 's/.* pag=\([0-9]*\) .*/\1/')
[ -n "$MP" ] && [ "$MP" -gt 0 ] && [ "$MP" -le 32 ] || fail "zone ls m: pag=$MP fuera de 1..32"
want "zone svc add m hola" "zone fail 91 servicios-en-marcha"
want "zone svc del m gastb" "zone fail 91 servicios-en-marcha"
want "zone boot m bg" "zone fail 44 zona-activa"
echo "ok   (c) zone boot m bg: gasta y gastb a la vez en m (ps pid=1 y pid=2 en zona $ZM, svc list running, stat proc=2 svcs=2 vivos=2, ls proc=2/3, pag=$MP); en marcha: add/del 91"

# (e) zone halt m: los dos procesos, sin fugas
want "zone halt m" "zone halted m pag=0" 100
typewait "spin 20" 200
waitline "zone bg end m estado=halted pag=0" 100
settle
typewait "echo fin" 30
waitline "zone bg fin mem=[0-9]* antes=[0-9]*" 100
settle
B=$(clean | grep '^zone bg fin mem=' | tail -1)
[ "$(echo "$B" | sed 's/.*mem=\([0-9]*\) .*/\1/')" = "$(echo "$B" | sed 's/.*antes=//')" ] || fail "fuga tras zone halt m: $B"
[ -z "$(psz "$ZM")" ] || fail "ps: quedaron procesos de m: $(psz "$ZM")"
F1=$(pfree)
[ "$F1" = "$F0" ] || fail "fork free: $F0 antes de m, $F1 después de zone halt m"
want "zone stat m" "zone stat m estado=halted restart=never restarts=0/3 last_exit=301 halt=1 pend=0 proc=0 svcs=2 vivos=0"
want "zone svc list m" "zone svc m 0 gasta pid=- estado=stopped"
inwin "zone svc list m" "zone svc m total=2/4 vivos=0"
zls m | grep -q " proc=0/3 pag=0 " || fail "zone ls m tras halt: $(zls m)"
echo "ok   (e) zone halt m retira gasta y gastb: bg end halted pag=0, $B, fork free $F0 = $F1, ps sin procesos de m, stat proc=0 vivos=0"

# (c) cuotas y arranques que no pueden armar todos los servicios
mf /m/c "name=c" "program=gasta" "service=gastb" "procs=2" "cputot=40"
ZC=$(created /m/c c)
want "zone boot c bg" "zone boot bg c pid=1 svcs=2 pids=1,2" 100
waitline "zone bg end c estado=cpu-stopped pag=0" 300
settle
[ "$(clean | grep -c "^zone cpu-stopped c pid=")" = 2 ] || fail "cputot de c tenía que retirar a sus 2 servicios: $(clean | grep "^zone cpu-stopped c ")"
typewait "echo fin" 30
waitline "zone bg fin mem=[0-9]* antes=[0-9]*" 100
settle
B=$(clean | grep '^zone bg fin mem=' | tail -1)
[ "$(echo "$B" | sed 's/.*mem=\([0-9]*\) .*/\1/')" = "$(echo "$B" | sed 's/.*antes=//')" ] || fail "fuga tras cpu-stopped de c: $B"
want "zone stat c" "zone stat c estado=cpu-stopped restart=never restarts=0/3 last_exit=300 halt=0 pend=0 proc=0 svcs=2 vivos=0"
want "zone destroy c" "zone destroyed $ZC"
mf /m/p1 "name=p1" "program=gasta" "service=gastb" "procs=1"
created /m/p1 p1 >/dev/null
want "zone boot p1 bg" "zone fail 96 servicios-sobre-procs"
want "zone boot p1" "zone fail 96 servicios-sobre-procs"
want "zone stat p1" "zone stat p1 estado=defined restart=never restarts=0/3 last_exit=- halt=0 pend=0 proc=0 svcs=2 vivos=0"
want "zone destroy p1" "zone destroyed [0-9]*"
mf /m/n "name=n" "program=gasta" "service=nope"
ZN=$(created /m/n n)
want "zone boot n bg" "zone fail 51 programa-inexistente"
want "zone boot n" "zone fail 51 programa-inexistente"
[ -z "$(psz "$ZN")" ] || fail "ps: quedó gasta de n tras el fallo de nope: $(psz "$ZN")"
want "zone stat n" "zone stat n estado=defined restart=never restarts=0/3 last_exit=- halt=0 pend=0 proc=0 svcs=2 vivos=0"
zls n | grep -q " proc=0/2 pag=0 " || fail "zone ls n tras el fallo: $(zls n)"
want "zone destroy n" "zone destroyed $ZN"
# Memoria para uno solo: el primero se arma, el segundo no cabe (55) y el primero se retira.
HALF=$((MP / 2 + 1))
[ $((HALF * 2)) -gt "$MP" ] && [ "$HALF" -lt "$MP" ] || fail "no se puede elegir mem= para q (pag=$MP)"
mf /m/q "name=q" "program=gasta" "service=gastb" "mem=$HALF"
ZQ=$(created /m/q q)
want "zone boot q bg" "zone fail 55 sin-memoria"
want "zone boot q" "zone fail 55 sin-memoria"
[ -z "$(psz "$ZQ")" ] || fail "ps: quedó un proceso de q: $(psz "$ZQ")"
zls q | grep -q " proc=0/2 pag=0 " || fail "zone ls q tras el fallo: $(zls q)"
want "zone stat q" "zone stat q estado=defined restart=never restarts=0/3 last_exit=- halt=0 pend=0 proc=0 svcs=2 vivos=0"
F2=$(pfree)
[ "$F2" = "$F0" ] || fail "fork free: $F0 antes, $F2 tras los arranques fallidos"
want "zone destroy q" "zone destroyed $ZQ"
clean | grep -q "zone leak" && fail "zone leak en el arranque 1"
echo "ok   (q) cuotas: cputot=40 de c retira a sus 2 servicios (cpu-stopped, sin fuga); procs=1 con 2 servicios 96; segundo programa inexistente 51; mem=$HALF para uno solo 55: sin procesos ni marcos ($F0 = $F2)"

# (s) primer plano y SMF-01 con dos servicios
mf /m/r "name=r" "program=hola" "service=zpget"
created /m/r r >/dev/null
typewait "zone boot r" 300
inwin "zone boot r" "zone boot r svcs=2 pids=1,2"
inwin "zone boot r" "desde disco"
win "zone boot r" | grep -q "^exit pid=1 " || fail "zone boot r sin exit pid=1: $(win 'zone boot r' | tr '\n' '|')"
win "zone boot r" | grep -q "^exit pid=2 " || fail "zone boot r sin exit pid=2: $(win 'zone boot r' | tr '\n' '|')"
inwin "zone boot r" "zone boot end r estado=exited pag=0"
win "zone boot r" | grep -q "zone leak" && fail "zone boot r: zone leak"
want "zone stat r" "zone stat r estado=exited restart=never restarts=0/3 last_exit=0 halt=0 pend=0 proc=0 svcs=2 vivos=0"
want "zone destroy r" "zone destroyed [0-9]*"
mf /m/f2 "name=f2" "program=falla" "service=fallb" "syscalls=1,5,28" "restart=on-failure" "max_restarts=1"
created /m/f2 f2 >/dev/null
typewait "zone boot f2" 900
W=$(win "zone boot f2")
[ "$(printf '%s\n' "$W" | grep -cx 'falla va')" = 4 ] || fail "zone boot f2: falla y fallb tenían que correr 2 veces cada uno: $(printf '%s' "$W" | tr '\n' '|')"
[ "$(printf '%s\n' "$W" | grep -cx 'zone boot f2 svcs=2 pids=1,2')" = 2 ] || fail "zone boot f2: 2 arranques con los 2 servicios: $(printf '%s' "$W" | tr '\n' '|')"
printf '%s\n' "$W" | grep -qx "zone restart f2 1/1 last_exit=270" || fail "zone boot f2 sin 'zone restart f2 1/1 last_exit=270'"
printf '%s\n' "$W" | grep '^zone boot end f2 ' | tail -1 | grep -qx "zone boot end f2 estado=maintenance pag=0" || fail "f2 no terminó en maintenance: $(printf '%s' "$W" | tr '\n' '|')"
printf '%s\n' "$W" | grep -q "zone leak" && fail "zone boot f2: zone leak"
want "zone stat f2" "zone stat f2 estado=maintenance restart=on-failure restarts=1/1 last_exit=270 halt=0 pend=0 proc=0 svcs=2 vivos=0"
want "zone destroy f2" "zone destroyed [0-9]*"
echo "ok   (s) primer plano: r (hola + zpget) corre los dos y termina exited; f2 (falla + fallb, on-failure 1) se reinicia una vez relanzando los dos (4 'falla va') y queda maintenance"

# (d) persistencia
want "zone autoboot m on" "zone fail 68 manifiesto-no-guardado"
want "zone save m" "zone save m ok autoboot=0 bytes=[0-9]*"
want "zone autoboot m on" "zone autoboot m on ok"
M_LINES=("lzm=1" "name=m" "program=gasta" "mem=32" "procs=3" "cpu=-" "cputot=-" "syscalls=1,5,6,7,8" "ip=-" "autoboot=1" "service=gastb")
[ "$(saved m)" = "$(expect_saved "${M_LINES[@]}")" ] || fail "/etc/zonas/m: $(saved m | tr '\n' '|')"
want "zone show m" "zone show m name=m program=gasta mem=32 procs=3 cpu=- cputot=- syscalls=1,5,6,7,8 ip=- autoboot=1 service=gastb"
smf /etc/zonas/sd $(BODY sd) "service=zpget"
smf /etc/zonas/sf $(BODY sf) "service=hola" "service=gasta" "service=gastb" "service=falla"
smf /etc/zonas/sp $(BODY sp) "service=a/b"
smf /etc/zonas/so $(BODY so) "service=hola" "max_restarts=2"
smf /etc/zonas/sg $(BODY sg) "restart=always" "service=hola"
typewait "zone disk" 50
inwin "zone disk" "zone disk sd fail 93 servicio-duplicado"
inwin "zone disk" "zone disk sf fail 92 servicios-llenos"
inwin "zone disk" "zone disk sp fail 47 programa-invalido"
inwin "zone disk" "zone disk so fail 73 manifiesto-corrupto"
inwin "zone disk" "zone disk sg ok autoboot=0 sin-cargar"
inwin "zone disk" "zone disk m ok autoboot=1 definida"
inwin "zone disk" "zone disk u ok autoboot=0 definida"
typewait "echo apagar" 30
stop_qemu
echo "ok   (d) zone save m: service=gastb al final dentro del CRC (byte a byte, autoboot=1); a mano: service= repetido 93, cuatro extra 92, '/' 47, fuera de orden 73, sg bueno"

# ================= Arranque 2 =================
start_qemu
waitline "zone autoload ok cargadas=3 ya=0 rechazadas=4" 100
waitline "zone boot bg m pid=1 svcs=2 pids=1,2" 100
ngasta 2
typewait "spin 30" 200
want "zone svc list m" "zone svc m 0 gasta pid=1 estado=running"
inwin "zone svc list m" "zone svc m 1 gastb pid=2 estado=running"
inwin "zone svc list m" "zone svc m total=2/4 vivos=2"
ZM2=$(zls m | awk '{ print $2 }')
[ "$(printf '%s\n' "$(psz "$ZM2")" | grep -c '^ps ')" = 2 ] || fail "arranque 2: ps sin los 2 procesos de m"
want "zone stat m" "zone stat m estado=running restart=never restarts=0/3 last_exit=- halt=0 pend=0 proc=2 svcs=2 vivos=2"
want "zone show m" "zone show m name=m program=gasta mem=32 procs=3 cpu=- cputot=- syscalls=1,5,6,7,8 ip=- autoboot=1 service=gastb"
want "zone show u" "zone show u name=u program=hola mem=16 procs=2 cpu=- cputot=- syscalls=1,5,6,7,8 ip=- autoboot=0"
want "zone svc list u" "zone svc u 0 hola pid=- estado=stopped"
want "zone svc list sg" "zone svc sg 1 hola pid=- estado=stopped"
inwin "zone svc list sg" "zone svc sg 0 zpget pid=- estado=stopped"
want "zone show sg" "zone show sg name=sg program=zpget mem=16 procs=2 cpu=- cputot=- syscalls=1,5,6,7,8 ip=- autoboot=0 restart=always service=hola"
want "zone halt m" "zone halted m pag=0" 100
typewait "spin 20" 200
waitline "zone bg end m estado=halted pag=0" 100
settle
typewait "echo fin" 30
waitline "zone bg fin mem=[0-9]* antes=[0-9]*" 100
settle
B=$(clean | grep '^zone bg fin mem=' | tail -1)
[ "$(echo "$B" | sed 's/.*mem=\([0-9]*\) .*/\1/')" = "$(echo "$B" | sed 's/.*antes=//')" ] || fail "arranque 2: fuga tras zone halt m: $B"
[ -z "$(psz "$ZM2")" ] || fail "arranque 2: quedaron procesos de m"
want "zone policy sg never" "zone policy sg never max=3 ok"
typewait "zone boot sg" 300
inwin "zone boot sg" "zone boot sg svcs=2 pids=1,2"
inwin "zone boot sg" "desde disco"
inwin "zone boot sg" "zone boot end sg estado=exited pag=0"
for n in sd sf sp so; do want "zone unsave $n" "zone unsave $n ok"; done
want "fs scrub" "fs scrub ok bloques=[0-9]*"
clean | grep -q "zone leak" && fail "zone leak en el arranque 2"
typewait "echo vivo" 30
has "vivo" || fail "el shell no respondió"
echo "ok   (g) tras reiniciar QEMU: m arranca sola (autoboot) con gasta y gastb (svc list, ps, stat svcs=2 vivos=2, show service=gastb); u igual; sg (a mano) corre sus dos servicios; zone halt m sin fuga"
echo "PASS: qemu_zonasvc01_test"
