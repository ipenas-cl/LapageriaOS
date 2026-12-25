#!/usr/bin/env bash
# ZONA-NET-01: IP exclusiva por zona con `zone ip <nombre> [a.b.c.d|off]` y el
# aislamiento de la red por zona (docs/zonas.md «IP exclusiva con zone ip» y
# docs/red.md «IP exclusiva por zona (ZONA-NET-01)»). Dos arranques de QEMU
# sobre el MISMO disco de datos, con una e1000 y slirp. hostfwd lleva puertos
# UDP del host al 7777 de cinco IP del invitado: 10.0.2.21 (zona za), 10.0.2.22
# (zona zb), 10.0.2.15 (la global), 10.0.2.23 (zona zc, sin manifiesto) y
# 10.0.2.24 (ninguna zona). filter-dump guarda la captura para tcpdump.
#
#   (a) za y zb nacen de manifiestos sin ip= (sin red: ip=- local=-).
#   (b) códigos de `zone ip`, cada hecho con el suyo: 30 zona inexistente (y sin
#       nombre), 85 la global, 61 ip-duplicada (la global 10.0.2.15, la de la
#       otra zona, y un manifiesto nuevo con la IP que puso `zone ip`), 62
#       ip-reservada (10.0.2.2, 0.0.0.0, 255.255.255.255, 127.0.0.1,
#       224.0.0.1), 60 ip-mal-formada (10.0.2.256, 10.0.2, letras, 010.0.2.21,
#       cadena larga), 63 algo después del valor. za=10.0.2.21 y zb=10.0.2.22
#       se ven en `zone ip`, `zone list`, `zone ls` y `net stat` (viva=0: las
#       zonas están defined).
#   (c) zona sin manifiesto zc: sin `zone net` ip=- local=-; con `zone net`
#       local=10.0.2.15 (la de la global, como siempre); `zone ip zc 10.0.2.23`
#       le da la suya: udpeco en zc (primer plano) contesta por 10.0.2.23.
#       `zone ip zc off`: vuelve a la global y 10.0.2.23 deja de contestar.
#   (d) za y zb con zeco en segundo plano, el mismo puerto 7777, y la global con
#       un socket del kernel en 10.0.2.15:7777 (`udp kbind`). 84 zona-en-marcha
#       al cambiar o quitar la IP de una zona running. Lo que va a 10.0.2.21 lo
#       contesta za ("za:<datos>") y no lo ve zb ni la global; lo de 10.0.2.22,
#       zb; lo de 10.0.2.15, la global (`udp kq`) y ninguna zona; 10.0.2.24 no
#       contesta. `zone halt za`: 10.0.2.21 deja de contestar (viva=0), zb
#       sigue. `net stat` drop=0.
#   (e) zone save za (ip=10.0.2.21) y zb tras `zone ip zb off` (ip=-), y un
#       manifiesto guardado a mano SIN línea ip= (zv). Reinicio real de QEMU
#       sobre el mismo disco: el autoload carga las tres; za vuelve con
#       10.0.2.21 (y zeco en za contesta por ella), zb y zv sin IP. `zone ip za
#       off` la limpia.
#   (f) el pcap del primer arranque: ARP reply del invitado por 10.0.2.21,
#       10.0.2.22 y 10.0.2.23 y no por 10.0.2.24; las respuestas UDP salen de
#       10.0.2.21 con "za:", de 10.0.2.22 con "zb:" y de 10.0.2.23 (udpeco),
#       ninguna de 10.0.2.15:7777 ni de 10.0.2.24; "za:" nunca sale de otra IP
#       ni "zb:" tampoco.
#
# Cada comprobación que falla deja una línea FAIL y la prueba sigue; termina en
# 1 si hubo alguna. Si el shell deja de contestar, termina ahí.
# Uso: tests/qemu_zonanet01_test.sh [imagen]. Necesita qemu-system-x86_64,
# socat, tcpdump, gzip y od. ZONANET_PCAP=ruta guarda la captura del primer
# arranque y ZONANET_SERIAL=ruta el serial de los dos.
set -u
IMAGE=${1:-build/lapageriaos.img}
DATA_SRC=$(dirname "$IMAGE")/data.img
if [ ! -f "$DATA_SRC" ]; then echo "FAIL: no data image $DATA_SRC"; exit 1; fi
SOCAT=$(command -v socat) || { echo "FAIL: falta socat"; exit 1; }
TCPDUMP=$(command -v tcpdump) || { echo "FAIL: falta tcpdump"; exit 1; }
command -v gzip >/dev/null || { echo "FAIL: falta gzip"; exit 1; }
TMP=$(mktemp -d); MON=$TMP/mon.sock; SERIAL=$TMP/serial.log
DATA=$TMP/data.img
BOOT=$TMP/boot.img
PCAP=$TMP/red1.pcap
ALLSERIAL=$TMP/serial-all.log
cp "$IMAGE" "$BOOT"
QPID=""
PA=0; PB=0; PG=0; PC=0; PX=0
NFAIL=0
SECTORS=$(( $(wc -c < "$DATA_SRC") / 512 ))
dd if=/dev/zero of="$DATA" bs=512 count="$SECTORS" status=none
: > "$ALLSERIAL"

stop_qemu() {
    if [ -n "${QPID:-}" ] && kill -0 "$QPID" 2>/dev/null; then
        echo quit | "$SOCAT" - UNIX-CONNECT:"$MON" >/dev/null 2>&1 || true
        local i
        for i in $(seq 50); do
            if ! kill -0 "$QPID" 2>/dev/null; then
                wait "$QPID" 2>/dev/null || true
                QPID=""
                tr -d '\r' < "$SERIAL" >> "$ALLSERIAL" 2>/dev/null || true
                return 0
            fi
            sleep 0.1
        done
        kill "$QPID" 2>/dev/null || true
        wait "$QPID" 2>/dev/null || true
        QPID=""
        tr -d '\r' < "$SERIAL" >> "$ALLSERIAL" 2>/dev/null || true
    fi
}
trap 'stop_qemu; if [ -n "${ZONANET_PCAP:-}" ] && [ -f "$PCAP" ]; then cp "$PCAP" "$ZONANET_PCAP"; fi; if [ -n "${ZONANET_SERIAL:-}" ]; then cp "$ALLSERIAL" "$ZONANET_SERIAL"; fi; rm -rf "$TMP"' EXIT

# Error fatal: el shell no responde o falta algo del anfitrión.
fail() {
    echo "FAIL: $*"
    echo "--- serial ---"
    tr -d '\r' < "$SERIAL" 2>/dev/null | tail -80 || true
    exit 1
}
# Comprobación que falla: se anota y se sigue.
bad() {
    echo "FAIL: $*"
    NFAIL=$((NFAIL + 1))
}
# okif <texto>: `ok` si ninguna comprobación falló desde el okif anterior.
MARK=0
okif() {
    if [ "$NFAIL" -eq "$MARK" ]; then echo "ok   $*"; else echo "FAIL: sección con $((NFAIL - MARK)) fallas: $*"; fi
    MARK=$NFAIL
}

# start_qemu <pcap>: QEMU con hostfwd UDP a las cinco IP.
start_qemu() {
    local try
    for try in 1 2 3 4 5 6; do
        PA=$((20000 + RANDOM % 20000))
        PB=$((PA + 1)); PG=$((PA + 2)); PC=$((PA + 3)); PX=$((PA + 4))
        : > "$SERIAL"
        rm -f "$MON" "$1"
        qemu-system-x86_64 -cpu qemu64 -drive format=raw,file="$BOOT" \
            -drive file="$DATA",format=raw,if=ide,index=1 \
            -display none -no-reboot \
            -nic none -netdev "user,id=n0,hostfwd=udp:127.0.0.1:$PA-10.0.2.21:7777,hostfwd=udp:127.0.0.1:$PB-10.0.2.22:7777,hostfwd=udp:127.0.0.1:$PG-10.0.2.15:7777,hostfwd=udp:127.0.0.1:$PC-10.0.2.23:7777,hostfwd=udp:127.0.0.1:$PX-10.0.2.24:7777" \
            -device e1000,netdev=n0 -object filter-dump,id=f0,netdev=n0,file="$1" \
            -serial file:"$SERIAL" -monitor unix:"$MON",server,nowait &
        QPID=$!
        sleep 0.5
        if kill -0 "$QPID" 2>/dev/null; then
            local i
            for i in $(seq 150); do grep -q "lapageria> " "$SERIAL" 2>/dev/null && return 0; sleep 0.2; done
            fail "no shell prompt"
        fi
        wait "$QPID" 2>/dev/null || true
        QPID=""
    done
    fail "qemu did not start (hostfwd o disco)"
}

. "$(dirname "$0")/qemu_mon.sh"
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
clean() { tr -d '\r' < "$SERIAL"; }
has() { clean | grep -qx -- "$1"; }
count() { clean | grep -cx -- "$1" || true; }
# waitcount <línea> <n> <décimas>: 0 si la línea aparece n veces a tiempo.
waitcount() {
    local i
    for i in $(seq "$3"); do
        if [ "$(count "$1")" -ge "$2" ]; then return 0; fi
        sleep 0.1
    done
    return 1
}
# Salida de la última corrida del comando $1 (hasta el prompt siguiente).
win() {
    clean | awk -v c="lapageria> $1" '
        $0 == c { buf = ""; cap = 1; next }
        cap && /^lapageria> / { cap = 0 }
        cap { buf = buf $0 "\n" }
        END { printf "%s", buf }'
}
# want <comando> <línea exacta> [décimas]: corre el comando y exige la línea.
want() {
    typewait "$1" "${3:-50}"
    win "$1" | grep -qx -- "$2" || bad "'$1' debía dar '$2': $(win "$1" | tr '\n' '|')"
}
# inwin <comando> <regex>: la última corrida de $1 tiene una línea que calza.
inwin() { win "$1" | grep -qx -- "$2" || bad "'$1' sin '$2': $(win "$1" | tr '\n' '|')"; }
notinwin() { if win "$1" | grep -qx -- "$2"; then bad "'$1' no debía tener '$2'"; fi; }
# mf <archivo> <línea>...: un archivo nuevo, una línea por `fs append`.
mf() {
    local f=$1 l
    shift
    typewait "fs rm $f" 30
    for l in "$@"; do
        typewait "fs append $f $l" 30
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
# Espera a que el prompt deje de moverse (una zona en segundo plano escribió y
# el shell lo volvió a mostrar).
settle() {
    local a b i
    for i in $(seq 20); do
        a=$(prompts); sleep 0.3; b=$(prompts)
        [ "$a" = "$b" ] && return 0
    done
}
# ask <puerto> <datos>: manda un datagrama al puerto del host y escribe lo que
# vuelva en 2 s (nada si no contesta nadie). shut-none: sin él socat manda un
# datagrama vacío al cerrar la entrada, y zeco también lo contestaría.
ask() { printf '%s' "$2" | "$SOCAT" -t2 - UDP:127.0.0.1:"$1",shut-none 2>/dev/null; }

# ================= Arranque 1 =================
start_qemu "$PCAP"
typewait "fs format" 50
want "zone eco" "zone eco plant ok"
want "udp plant" "udp plant ok" 80
typewait "fs mkdir /m" 30

# ---- (a) zonas con manifiesto sin ip= ----
NET="syscalls=1,5,7,12,13,14,15,16"
mf /m/za "name=za" "program=zeco" "mem=32" "$NET"
want "zone create /m/za" "zone created 1 za defined"
mf /m/zb "name=zb" "program=zeco" "mem=32" "$NET"
want "zone create /m/zb" "zone created 2 zb defined"
want "zone ip za" "zone ip za ip=- local=-"
zl za | grep -q " ip=-$" || bad "zone list za sin IP: $(zl za)"
okif "(a) za y zb de manifiestos sin ip=: zone ip za da ip=- local=- y zone list ip=-"

# ---- (b) códigos y asignación ----
want "zone ip" "zone fail 30 zona-inexistente"
want "zone ip nada 10.0.2.21" "zone fail 30 zona-inexistente"
want "zone ip nada" "zone fail 30 zona-inexistente"
want "zone ip global 10.0.2.21" "zone fail 85 ip-de-la-global"
want "zone ip global" "zone fail 85 ip-de-la-global"
want "zone ip za 10.0.2.15" "zone fail 61 ip-duplicada"
for v in 10.0.2.2 0.0.0.0 255.255.255.255 127.0.0.1 224.0.0.1; do
    want "zone ip za $v" "zone fail 62 ip-reservada"
done
for v in 10.0.2.256 10.0.2 abc 010.0.2.21 10.0.2.21.1 10.0.2.1600000000000 10..2.21; do
    want "zone ip za $v" "zone fail 60 ip-mal-formada"
done
want "zone ip za 10.0.2.21 extra" "zone fail 63 modo-desconocido"
want "zone ip za" "zone ip za ip=- local=-"
okif "(b) códigos: 30 sin nombre o zona inexistente, 85 la global, 61 la IP de la global, 62 reservadas (puerta, 0.0.0.0, difusión, loopback, multicast), 60 mal formadas, 63 argumento de más; ninguno cambió la IP"

want "zone ip za 10.0.2.21" "zone ip za 10.0.2.21 ok"
want "zone ip zb 10.0.2.21" "zone fail 61 ip-duplicada"
want "zone ip zb 10.0.2.22" "zone ip zb 10.0.2.22 ok"
want "zone ip za 10.0.2.21" "zone ip za 10.0.2.21 ok"
want "zone ip za" "zone ip za ip=10.0.2.21 local=10.0.2.21"
want "zone ip zb" "zone ip zb ip=10.0.2.22 local=10.0.2.22"
mf /m/zd "name=zd" "program=zeco" "ip=10.0.2.22"
want "zone create /m/zd" "zone fail 61 ip-duplicada"
zl za | grep -qx "zone list 1 za estado=defined mem=0/32 max=0 cpu=0/20 ticks=0/- prog=zeco ip=10.0.2.21" || bad "zone list za: $(zl za)"
zl zb | grep -q " ip=10.0.2.22$" || bad "zone list zb: $(zl zb)"
typewait "zone ls" 30
win "zone ls" | grep -qx "zone 1 za root=/zonas/za .* ip=10.0.2.21" || bad "zone ls za: $(win 'zone ls' | tr '\n' '|')"
win "zone ls" | grep -qx "zone 2 zb root=/zonas/zb .* ip=10.0.2.22" || bad "zone ls zb: $(win 'zone ls' | tr '\n' '|')"
win "zone ls" | grep -q "^zone 0 global .* ip=" && bad "zone ls: la global no lleva ip= (su IP es fija)"
typewait "net stat" 30
inwin "net stat" "net ip 0 global 10.0.2.15 viva=1"
inwin "net stat" "net ip 1 za 10.0.2.21 viva=0"
inwin "net stat" "net ip 2 zb 10.0.2.22 viva=0"
okif "(b) zone ip za 10.0.2.21 y zb 10.0.2.22: la de za en zb 61, repetir la propia sirve, un manifiesto con 10.0.2.22 61; zone ip, zone list, zone ls y net stat (viva=0, defined)"

# ---- (c) zona sin manifiesto ----
want "zone create zc 8" "zone created 3"
want "zone ip zc" "zone ip zc ip=- local=-"
want "zone net zc" "zone net ok"
want "zone ip zc" "zone ip zc ip=- local=10.0.2.15"
want "zone ip zc 10.0.2.23" "zone ip zc 10.0.2.23 ok"
want "zone ip zc" "zone ip zc ip=10.0.2.23 local=10.0.2.23"
zl zc | grep -q "^zone list 3 zc estado=sin-manifiesto .* ip=10.0.2.23$" || bad "zone list zc: $(zl zc)"
want "net up" "net up ok" 150
typewait "net stat" 30
inwin "net stat" "net ip 3 zc 10.0.2.23 viva=1"
L0=$(count "udp listen")
typeline "zone exec zc udpeco"
waitcount "udp listen" $((L0 + 1)) 100 || bad "udpeco en zc no abrió el 7777"
r=$(ask "$PC" "hola23")
[ "$r" = "hola23" ] || bad "udpeco en zc (10.0.2.23): socat recibió [$r]"
waitcount "zone exec ok" 1 100 || bad "zone exec zc no terminó"
settle
has "udp ptr denied" || bad "udpeco en zc: punteros malos"
want "zone ip zc off" "zone ip zc off ok"
want "zone ip zc" "zone ip zc ip=- local=10.0.2.15"
r=$(ask "$PC" "nadie23")
[ -z "$r" ] || bad "10.0.2.23 contestó después de zone ip zc off: [$r]"
okif "(c) zc sin manifiesto: sin zone net ip=- local=-; con zone net local=10.0.2.15; zone ip zc 10.0.2.23: udpeco contesta por 10.0.2.23 (viva=1); zone ip zc off: vuelve a la global y 10.0.2.23 calla"

# ---- (d) za y zb a la vez, el mismo puerto, y la global ----
want "fs write /zonas/za/tag za" "fs write ok"
want "fs write /zonas/zb/tag zb" "fs write ok"
want "udp kbind 7777" "udp kbind 7777 ok"
typewait "zone boot za bg" 50; inwin "zone boot za bg" "zone boot bg za pid=[0-9]*"
waitcount "zeco za bind=0" 1 100 || bad "zeco en za: no hay 'zeco za bind=0'"
settle
typewait "zone boot zb bg" 50; inwin "zone boot zb bg" "zone boot bg zb pid=[0-9]*"
waitcount "zeco zb bind=0" 1 100 || bad "zeco en zb: no hay 'zeco zb bind=0'"
settle
want "zone ip za 10.0.2.25" "zone fail 84 zona-en-marcha"
want "zone ip za off" "zone fail 84 zona-en-marcha"
want "zone ip zb 10.0.2.21" "zone fail 84 zona-en-marcha"
want "zone ip za" "zone ip za ip=10.0.2.21 local=10.0.2.21"
typewait "net stat" 30
inwin "net stat" "net ip 1 za 10.0.2.21 viva=1"
inwin "net stat" "net ip 2 zb 10.0.2.22 viva=1"
okif "(d) za y zb running con zeco en 7777: cambiar o quitar la IP de una zona en marcha da 84 (la IP no cambia); net stat viva=1"

r=$(ask "$PA" "para21")
[ "$r" = "za:para21" ] || bad "10.0.2.21: socat recibió [$r], esperaba za:para21"
r=$(ask "$PB" "para22")
[ "$r" = "zb:para22" ] || bad "10.0.2.22: socat recibió [$r], esperaba zb:para22"
settle
want "udp kq" "udp kq 7777 n=0 dato=-"
r=$(ask "$PG" "para15")
[ -z "$r" ] || bad "10.0.2.15: contestó una zona: [$r]"
want "udp kq" "udp kq 7777 n=1 dato=para15"
r=$(ask "$PX" "para24")
[ -z "$r" ] || bad "10.0.2.24 (sin zona) contestó: [$r]"
r=$(ask "$PA" "otra21")
[ "$r" = "za:otra21" ] || bad "10.0.2.21 otra vez: [$r]"
settle
has "zeco za rx=para21 tx=0" || bad "za no anotó para21"
has "zeco zb rx=para22 tx=0" || bad "zb no anotó para22"
has "zeco za rx=otra21 tx=0" || bad "za no anotó otra21"
clean | grep -q "^zeco zb rx=para21\|^zeco zb rx=otra21" && bad "zb recibió lo de 10.0.2.21"
clean | grep -q "^zeco za rx=para22" && bad "za recibió lo de 10.0.2.22"
clean | grep -q "^zeco .* rx=para15" && bad "una zona recibió lo de la global (10.0.2.15)"
clean | grep -q "^zeco .* rx=para24" && bad "una zona recibió lo de 10.0.2.24"
want "udp kq" "udp kq 7777 n=0 dato=-"
typewait "net stat" 30
inwin "net stat" "net ip drop=0"
okif "(d) el 7777 en 10.0.2.21, 10.0.2.22 y 10.0.2.15 a la vez: 10.0.2.21 lo contesta solo za (za:...), 10.0.2.22 solo zb, 10.0.2.15 llega solo al socket de la global (udp kq n=1) y a ninguna zona; 10.0.2.24 no contesta; net ip drop=0"

want "zone halt za" "zone halted za pag=0"
typewait "net stat" 30
inwin "net stat" "net ip 1 za 10.0.2.21 viva=0"
r=$(ask "$PA" "halt21")
[ -z "$r" ] || bad "za halted contestó por 10.0.2.21: [$r]"
r=$(ask "$PB" "sigue22")
[ "$r" = "zb:sigue22" ] || bad "zb tras el halt de za: [$r]"
settle
clean | grep -q "^zeco .* rx=halt21" && bad "alguien recibió lo de 10.0.2.21 con za halted"
want "zone halt zb" "zone halted zb pag=0"
settle
want "udp kclose" "udp kclose ok"
has "zone leak" && bad "zone leak"
has "user killed.*" && bad "un proceso murió por un fallo"
okif "(d) zone halt za: viva=0 y 10.0.2.21 calla (nadie más recibe lo suyo); zb sigue contestando; halt de zb; sin zone leak"

# ---- (e) save, manifiesto sin ip= y reinicio ----
typewait "zone save za" 50
inwin "zone save za" "zone save za ok autoboot=0 bytes=[0-9]*"
typewait "fs cat /etc/zonas/za" 30
win "fs cat /etc/zonas/za" | grep -q "ip=10.0.2.21" || bad "/etc/zonas/za sin ip=10.0.2.21: $(win 'fs cat /etc/zonas/za' | tr '\n' '|')"
want "zone ip zb off" "zone ip zb off ok"
want "zone ip zb" "zone ip zb ip=- local=-"
typewait "zone save zb" 50
inwin "zone save zb" "zone save zb ok autoboot=0 bytes=[0-9]*"
typewait "fs cat /etc/zonas/zb" 30
win "fs cat /etc/zonas/zb" | grep -q "ip=-" || bad "/etc/zonas/zb sin ip=-: $(win 'fs cat /etc/zonas/zb' | tr '\n' '|')"
smf /etc/zonas/zv "lzm=1" "name=zv" "program=zeco" "mem=8" "procs=1" "cpu=-" "cputot=-" "syscalls=1,5,7" "autoboot=0"
want "zone disk" "zone disk zv ok autoboot=0 sin-cargar"
okif "(e) zone save za con ip=10.0.2.21; zone ip zb off y save con ip=-; un manifiesto guardado sin línea ip= (zv) pasa zone disk"
stop_qemu

# ================= Arranque 2 =================
start_qemu "$TMP/red2.pcap"
settle
for z in za zb zv; do
    clean | grep -qx "zone autoload $z loaded [0-9]* autoboot=0" || bad "autoload: $z no cargó: $(clean | grep '^zone autoload' | tr '\n' '|')"
done
clean | grep -qx "zone autoload ok cargadas=3 ya=0 rechazadas=0" || bad "autoload: $(clean | grep '^zone autoload' | tr '\n' '|')"
want "zone ip za" "zone ip za ip=10.0.2.21 local=10.0.2.21"
want "zone ip zb" "zone ip zb ip=- local=-"
want "zone ip zv" "zone ip zv ip=- local=-"
zl zv | grep -q " prog=zeco ip=-$" || bad "zone list zv: $(zl zv)"
typewait "zone show za" 30
win "zone show za" | grep -q " ip=10.0.2.21 " || bad "zone show za: $(win 'zone show za' | tr '\n' '|')"
typewait "zone show zv" 30
win "zone show zv" | grep -q " ip=- " || bad "zone show zv: $(win 'zone show zv' | tr '\n' '|')"
want "zone ip zb 10.0.2.21" "zone fail 61 ip-duplicada"
want "net up" "net up ok" 150
Z0=$(count "zeco za bind=0")
typewait "zone boot za bg" 50; inwin "zone boot za bg" "zone boot bg za pid=[0-9]*"
waitcount "zeco za bind=0" $((Z0 + 1)) 100 || bad "zeco en za tras el reinicio no abrió el 7777"
settle
r=$(ask "$PA" "boot2")
[ "$r" = "za:boot2" ] || bad "za tras el reinicio por 10.0.2.21: [$r]"
settle
want "zone halt za" "zone halted za pag=0"
settle
want "zone ip za off" "zone ip za off ok"
want "zone ip za" "zone ip za ip=- local=-"
zl za | grep -q " ip=-$" || bad "zone list za tras off: $(zl za)"
typewait "net stat" 30
notinwin "net stat" "net ip [0-9]* za .*"
okif "(e) reinicio real sobre el mismo disco: za vuelve con 10.0.2.21 (zone ip, zone show; zb no la puede tomar: 61) y zeco contesta por ella; zb (ip=-) y zv (sin línea ip=) cargan sin IP; zone ip za off la limpia"
stop_qemu

# ---- (f) la captura del primer arranque ----
arp=$("$TCPDUMP" -nn -r "$PCAP" arp 2>/dev/null || true)
for ip in 10.0.2.21 10.0.2.22 10.0.2.23; do
    echo "$arp" | grep -q "Reply $ip is-at" || bad "pcap: no hay ARP reply por $ip: $(echo "$arp" | tr '\n' '|')"
done
echo "$arp" | grep -q "Reply 10.0.2.24 is-at" && bad "pcap: el invitado contestó ARP por 10.0.2.24 (sin zona)"
u21=$("$TCPDUMP" -nn -A -r "$PCAP" 'udp and src host 10.0.2.21' 2>/dev/null || true)
u22=$("$TCPDUMP" -nn -A -r "$PCAP" 'udp and src host 10.0.2.22' 2>/dev/null || true)
u23=$("$TCPDUMP" -nn -A -r "$PCAP" 'udp and src host 10.0.2.23' 2>/dev/null || true)
u15=$("$TCPDUMP" -nn -A -r "$PCAP" 'udp and src host 10.0.2.15 and src port 7777' 2>/dev/null || true)
u24=$("$TCPDUMP" -nn -r "$PCAP" 'src host 10.0.2.24' 2>/dev/null || true)
echo "$u21" | grep -q "IP 10.0.2.21.7777 > 10.0.2.2" || bad "pcap: no hay UDP de 10.0.2.21:7777"
echo "$u21" | grep -q "za:para21" || bad "pcap: la respuesta za:para21 no salió de 10.0.2.21"
echo "$u21" | grep -q "zb:" && bad "pcap: salió algo de zb con la IP de za"
echo "$u22" | grep -q "IP 10.0.2.22.7777 > 10.0.2.2" || bad "pcap: no hay UDP de 10.0.2.22:7777"
echo "$u22" | grep -q "zb:para22" || bad "pcap: la respuesta zb:para22 no salió de 10.0.2.22"
echo "$u22" | grep -q "za:" && bad "pcap: salió algo de za con la IP de zb"
echo "$u23" | grep -q "IP 10.0.2.23.7777 > 10.0.2.2" || bad "pcap: no hay UDP de 10.0.2.23:7777 (udpeco en zc)"
[ -z "$u15" ] || bad "pcap: salió UDP de 10.0.2.15:7777: $(echo "$u15" | head -3 | tr '\n' '|')"
[ -z "$u24" ] || bad "pcap: salió algo de 10.0.2.24: $(echo "$u24" | head -3 | tr '\n' '|')"
okif "(f) pcap: ARP reply por 10.0.2.21, 10.0.2.22 y 10.0.2.23, no por 10.0.2.24; za:... sale de 10.0.2.21, zb:... de 10.0.2.22, udpeco de zc de 10.0.2.23; nada de 10.0.2.15:7777 ni de 10.0.2.24"

if [ "$NFAIL" -gt 0 ]; then
    echo "FAIL: qemu_zonanet01_test ($NFAIL comprobaciones)"
    exit 1
fi
echo "PASS: qemu_zonanet01_test"
