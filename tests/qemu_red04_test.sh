#!/usr/bin/env bash
# RED-04: el candado durmiente LK_NET y los comandos de red con zonas en
# segundo plano (docs/red.md «Candado LK_NET», docs/zonas.md «Candados y shell
# apropiable»).
#
# Un QEMU propio con una e1000 y slirp. hostfwd lleva dos puertos del host al
# 80 de 10.0.2.16 (zona wa) y 10.0.2.17 (zona wb), las dos con httpd en
# segundo plano. filter-dump guarda la captura para tcpdump. Mientras el host
# les pide páginas sin parar:
#
#   (a) `net ping`, `net arp`, `net|udp|tcp stat`, `udp plant` y un `rep` de
#       veinte rondas de ping, arp y stat corren desde el shell sin `shell
#       busy` ni cuelgue, y las zonas siguen contestando lo suyo. En la base
#       (1e23eeb) `net ping` con zonas en segundo plano da `shell busy` y la
#       prueba falla aquí.
#   (b) siguen exclusivos los que reinician o apagan el chip o la tabla de
#       sockets: net, net up, net down, net hold, udp test, tcp test, tcp
#       fault: `shell busy`.
#   (c) `lock hold net`: las syscalls de red de las zonas esperan el candado
#       (espera >= 1, parks net > 0) y siguen solas al soltarlo; las páginas
#       que se pidieron mientras tanto llegan igual.
#   (d) `lock hold net ... zone halt wa`: se retira la zona cuyo httpd espera
#       LK_NET: halted pag=0, esperas-muertas crece, wb sigue contestando, el
#       shell no se cuelga.
#   (e) `lock run net ... zone boot zr bg`: zred espera LK_NET en su primer
#       bind, sigue al soltarlo, sus resultados son los de su IP (10.0.2.19:
#       -98, -99 en las IP de wa y wb) y sale con exit (estado=exited pag=0).
#   (f) cierre: zone bg fin sin fuga; `lock` con todo libre, bug=0, viejos=0,
#       desorden=0, espera=0, parks net > 0 y pausas > 0; `net stat` cuenta
#       los ping y arp que se vieron; `trace count`: net-tx y net-rx cubren
#       los envíos de TCP, ping y arp; el pcap: eco ICMP de 10.0.2.15, TCP del
#       80 solo desde 10.0.2.16 y 10.0.2.17, cada página con su sitio.
#
# Cada comprobación que falla deja una línea FAIL y la prueba sigue; termina en
# 1 si hubo alguna. Si el shell deja de contestar, termina ahí.
# Uso: tests/qemu_red04_test.sh [imagen]. Necesita qemu-system-x86_64, socat,
# curl y tcpdump. RED04_SERIAL=ruta guarda el serial y RED04_PCAP=ruta la
# captura.
set -u
IMAGE=${1:-build/lapageriaos.img}
DATA_SRC=$(dirname "$IMAGE")/data.img
if [ ! -f "$DATA_SRC" ]; then echo "FAIL: no data image $DATA_SRC"; exit 1; fi
command -v socat >/dev/null || { echo "FAIL: falta socat"; exit 1; }
CURL=$(command -v curl) || { echo "FAIL: falta curl"; exit 1; }
TCPDUMP=$(command -v tcpdump) || { echo "FAIL: falta tcpdump"; exit 1; }
TMP=$(mktemp -d); MON=$TMP/mon.sock; SERIAL=$TMP/serial.log
DATA=$TMP/data.img
BOOT=$TMP/boot.img
PCAP=$TMP/red.pcap
cp "$IMAGE" "$BOOT"
QPID=""
PA=0; PB=0
NFAIL=0
TPIDS=""
SECTORS=$(( $(wc -c < "$DATA_SRC") / 512 ))
dd if=/dev/zero of="$DATA" bs=512 count="$SECTORS" status=none

stop_traffic() {
    local p
    for p in $TPIDS; do kill "$p" 2>/dev/null || true; wait "$p" 2>/dev/null || true; done
    TPIDS=""
}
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
trap 'stop_traffic; stop_qemu; if [ -n "${RED04_PCAP:-}" ] && [ -f "$PCAP" ]; then cp "$PCAP" "$RED04_PCAP"; fi; if [ -n "${RED04_SERIAL:-}" ]; then tr -d "\r" < "$SERIAL" > "$RED04_SERIAL"; fi; rm -rf "$TMP"' EXIT

fail() {
    echo "FAIL: $*"
    echo "--- serial ---"
    tr -d '\r' < "$SERIAL" 2>/dev/null | tail -80 || true
    exit 1
}
bad() {
    echo "FAIL: $*"
    NFAIL=$((NFAIL + 1))
}
MARK=0
okif() {
    if [ "$NFAIL" -eq "$MARK" ]; then echo "ok   $*"; else echo "FAIL: sección con $((NFAIL - MARK)) fallas: $*"; fi
    MARK=$NFAIL
}

start_qemu() {
    local try
    for try in 1 2 3 4 5 6; do
        PA=$((20000 + RANDOM % 20000))
        PB=$((PA + 1))
        : > "$SERIAL"
        rm -f "$MON" "$PCAP"
        qemu-system-x86_64 -cpu qemu64 -drive format=raw,file="$BOOT" \
            -drive file="$DATA",format=raw,if=ide,index=1 \
            -display none -no-reboot \
            -nic none -netdev "user,id=n0,hostfwd=tcp:127.0.0.1:$PA-10.0.2.16:80,hostfwd=tcp:127.0.0.1:$PB-10.0.2.17:80" \
            -device e1000,netdev=n0 -object filter-dump,id=f0,netdev=n0,file="$PCAP" \
            -serial file:"$SERIAL" -monitor unix:"$MON",server,nowait &
        QPID=$!
        sleep 0.5
        if kill -0 "$QPID" 2>/dev/null; then return 0; fi
        wait "$QPID" 2>/dev/null || true
        QPID=""
    done
    fail "qemu did not start (hostfwd o disco)"
}

. "$(dirname "$0")/qemu_mon.sh"
typeline() {
    local s=$1 i c k
    [ "${#s}" -le 79 ] || fail "línea de más de 79 caracteres: $s"
    for ((i = 0; i < ${#s}; i++)); do
        c=${s:i:1}
        case "$c" in " ") k=spc ;; "-") k=minus ;; "/") k=slash ;; ".") k=dot ;; "=") k=equal ;; ",") k=comma ;; ";") k=semicolon ;; *) k=$c ;; esac
        mon "sendkey $k"
    done
    mon "sendkey ret"
    sleep 0.2
}
clean() { tr -d '\r' < "$SERIAL"; }
prompts() { grep -c "lapageria> " "$SERIAL" 2>/dev/null || true; }
# typewait <comando> <décimas>: lo teclea y espera el prompt que sigue a la
# línea entera del comando. Con zonas en segundo plano el shell vuelve a
# mostrar el prompt (y lo tecleado) cuando una zona escribe mientras se
# teclea: contar prompts no basta.
typewait() {
    local from i
    from=$(clean | wc -l | tr -d ' ')
    typeline "$1"
    for i in $(seq "$2"); do
        if clean | awk -v f="$from" -v c="lapageria> $1" '
            NR <= f { next }
            $0 == c { seen = NR; next }
            seen && /^lapageria> / { done = 1 }
            END { exit !done }'; then return 0; fi
        sleep 0.1
    done
    fail "no prompt after: $1"
}
has() { clean | grep -qx "$1"; }
# cnt <regex extendida>: líneas enteras del serial que la cumplen.
cnt() { clean | grep -cxE "$1" || true; }
# waitre <regex> <n> <décimas>: 0 si hay n líneas así a tiempo.
waitre() {
    local i
    for i in $(seq "$3"); do
        if [ "$(cnt "$1")" -ge "$2" ]; then return 0; fi
        sleep 0.1
    done
    return 1
}
# Última línea que cumple la regex.
last() { clean | grep -xE "$1" | tail -1; }
win() {
    clean | awk -v c="lapageria> $1" '
        $0 == c { buf = ""; cap = 1; next }
        cap && /^lapageria> / { cap = 0 }
        cap { buf = buf $0 "\n" }
        END { printf "%s", buf }'
}
want() {
    typewait "$1" "${3:-50}"
    win "$1" | grep -qx "$2" || bad "'$1' debía dar '$2': $(win "$1" | tr '\n' '|')"
}
mf() {
    local f=$1 l
    shift
    typewait "fs rm $f" 30
    for l in "$@"; do
        typewait "fs append $f $l" 30
    done
}
settle() {
    local a b i
    for i in $(seq 20); do
        a=$(prompts); sleep 0.3; b=$(prompts)
        [ "$a" = "$b" ] && return 0
    done
}
busy() { cnt "shell busy: zonas en segundo plano"; }
# get <puerto> <cabeceras> <cuerpo>: 0 si contestó.
get() { : > "$2"; : > "$3"; "$CURL" -s -0 --max-time 8 -D "$2" -o "$3" "http://127.0.0.1:$1/"; }
# traffic <puerto> <sitio> <archivo> <n>: n páginas seguidas (0: hasta que
# exista $TMP/stop); por cada una `ok`, `mal` (otra página: se cruzaron las
# zonas) o `nada <código de curl>` en el archivo.
traffic() {
    local port=$1 site=$2 out=$3 n=$4 i=0 rc
    while :; do
        if [ "$n" -gt 0 ]; then [ "$i" -ge "$n" ] && break; else [ -f "$TMP/stop" ] && break; fi
        i=$((i + 1))
        "$CURL" -s -0 --max-time 8 -o "$out.b" "http://127.0.0.1:$port/" 2>/dev/null
        rc=$?
        if [ "$rc" = 0 ]; then
            if grep -q "<p>sitio: $site</p>" "$out.b"; then echo ok >> "$out"; else echo mal >> "$out"; fi
        else
            echo "nada $rc" >> "$out"
        fi
        sleep 0.1
    done
}
bgtraffic() {
    traffic "$@" &
    TPIDS="$TPIDS $!"
}
tcount() { grep -cx "$2" "$1" 2>/dev/null || true; }
# tfull: el contador `full` de `tcp stat` (SYN sin bloque libre: RST|ACK).
tfull() { typewait "tcp stat" 50; field "$(win "tcp stat" | grep '^tcp rx ' | tail -1)" full; }
# tcheck <sección> <mínimo de ok> <full antes> <archivo>...: ninguna página
# cruzada (mal) ni ningún cuelgue (un plazo vencido, curl 28, u otro error);
# al menos <mínimo> páginas con su sitio. El único error que se admite es el
# RST|ACK documentado de TCP cuando los 8 TCB están ocupados (docs/red.md:
# un SYN sin bloque libre recibe RST|ACK; curl 52 o 56), y solo si `tcp stat`
# lo contó (full creció). No es de RED-04: la base 1e23eeb hace lo mismo.
tcheck() {
    local sec=$1 min=$2 f0=$3 f1 ok mal rst oth
    shift 3
    ok=$(cat "$@" | grep -cx ok || true)
    mal=$(cat "$@" | grep -cx mal || true)
    rst=$(cat "$@" | grep -cxE 'nada (52|56)' || true)
    oth=$(( $(cat "$@" | wc -l) - ok - mal - rst ))
    [ "$mal" = 0 ] || bad "$sec: $mal páginas de otra zona"
    [ "$oth" = 0 ] || bad "$sec: $oth páginas sin respuesta que no son el RST de la tabla llena: $(cat "$@" | sort | uniq -c | tr '\n' ' ')"
    [ "$ok" -ge "$min" ] || bad "$sec: solo $ok páginas con su sitio (mínimo $min): $(cat "$@" | sort | uniq -c | tr '\n' ' ')"
    if [ "$rst" -gt 0 ]; then
        f1=$(tfull)
        [ "${f1:-0}" -gt "${f0:-0}" ] || bad "$sec: $rst RST sin que tcp stat contara la tabla llena (full $f0 -> $f1)"
    fi
    TSUM="ok=$ok rst-tabla-llena=$rst"
}
# Campo <nombre> <valor> de una línea `a b c d`: lo que sigue a la palabra.
field() { echo "$1" | tr ' ' '\n' | grep -A1 -x "$2" | tail -1; }
# Valor de clave=valor en una línea.
kv() { echo "$1" | tr ' ' '\n' | sed -n "s/^$2=\\(.*\\)\$/\\1/p" | head -1; }
lockline() { typewait "lock" 30; win "lock" | grep '^lock fs=' | tail -1; }

start_qemu
for _ in $(seq 150); do grep -q "lapageria> " "$SERIAL" 2>/dev/null && break; sleep 0.2; done
grep -q "lapageria> " "$SERIAL" || fail "no shell prompt"

typewait "fs format" 50
want "tcp plant" "tcp plant ok" 80
want "zone red" "zone red plant ok"
typewait "fs mkdir /m" 30
NET="syscalls=1,5,7,12,13,14,15,17,18,19,20,21,22,28"
mf /m/wa "name=wa" "program=httpd" "mem=32" "ip=10.0.2.16" "$NET"
want "zone create /m/wa" "zone created 1 wa defined"
mf /m/wb "name=wb" "program=httpd" "mem=32" "ip=10.0.2.17" "$NET"
want "zone create /m/wb" "zone created 2 wb defined"
mf /m/zr "name=zr" "program=zred" "mem=32" "ip=10.0.2.19" "$NET"
want "zone create /m/zr" "zone created 3 zr defined"
typewait "fs write /zonas/wa/sitio zona-wa" 30
typewait "fs write /zonas/wb/sitio zona-wb" 30
want "net up" "net up ok" 150
# Sin zonas en segundo plano: los comandos nuevos y sus errores.
want "net ping" "net ping ok ticks=[0-9]*" 80
want "net arp" "net arp ok ticks=[0-9]*" 80
want "lock hold xx 5" "lock fail 1 candado-desconocido"
want "lock foo" "usage: lock \[hold|run <fs|zone|net> <ticks> \[comando\]\]"
typewait "trace clear" 30
typewait "trace on net-tx" 30
typewait "trace on net-rx" 30
want "trace on" "trace on"
typewait "tcp stat" 30
T0=$(win "tcp stat" | grep '^tcp rx ' | tail -1)
okif "preparación: net up; net ping y net arp sin zonas: ok; lock hold xx: 1 candado-desconocido; lock foo: usage con net; trazas net-tx y net-rx prendidas"

# ---- (a) comandos de red con zonas en segundo plano y tráfico ----
want "zone boot wa bg" "zone boot bg wa pid=[0-9]*"
waitre "httpd listen 80" 1 100 || bad "wa: no hay 'httpd listen 80'"
settle
want "zone boot wb bg" "zone boot bg wb pid=[0-9]*"
waitre "httpd listen 80" 2 100 || bad "wb: no hay el segundo 'httpd listen 80'"
settle
get "$PA" "$TMP/ha" "$TMP/ba" || bad "wa no contestó antes de empezar"
grep -q "<p>sitio: zona-wa</p>" "$TMP/ba" || bad "wa: $(tr '\n' '|' < "$TMP/ba")"
FA=$(tfull)
B0=$(busy)
bgtraffic "$PA" zona-wa "$TMP/ta" 30
bgtraffic "$PB" zona-wb "$TMP/tb" 30
P0=$(cnt "net ping ok ticks=[0-9]+")
A0=$(cnt "net arp ok ticks=[0-9]+")
typewait "net ping" 80
waitre "net ping ok ticks=[0-9]+" $((P0 + 1)) 100 || true
typewait "net arp" 80
waitre "net arp ok ticks=[0-9]+" $((A0 + 1)) 100 || true
typewait "net stat" 50
typewait "udp stat" 50
typewait "tcp stat" 50
[ "$(busy)" = "$B0" ] || bad "net ping/arp/stat con zonas en segundo plano: shell busy ($(busy) > $B0); en la base 1e23eeb esto es lo esperado: falla"
[ "$(cnt "net ping ok ticks=[0-9]+")" -gt "$P0" ] || bad "net ping con zonas en segundo plano no dio ok: $(clean | grep -E '^(net ping|shell busy)' | tail -2 | tr '\n' '|')"
[ "$(cnt "net arp ok ticks=[0-9]+")" -gt "$A0" ] || bad "net arp con zonas en segundo plano no dio ok: $(clean | grep -E '^(net arp|shell busy)' | tail -2 | tr '\n' '|')"
win "net stat" | grep -qE '^net on 1 irq [0-9]+ irqs [0-9]+ isr [0-9]+ poll [0-9]+$' || bad "net stat: $(win 'net stat' | tr '\n' '|')"
win "net stat" | grep -qE '^net live arp [0-9]+ arpok [0-9]+ ping [0-9]+ pingok [0-9]+$' || bad "net stat sin net live: $(win 'net stat' | tr '\n' '|')"
win "udp stat" | grep -q '^udp rx ' || bad "udp stat: $(win 'udp stat' | tr '\n' '|')"
win "tcp stat" | grep -q '^tcp rx ' || bad "tcp stat: $(win 'tcp stat' | tr '\n' '|')"
want "udp plant" "udp plant ok" 80
P1=$(cnt "net ping ok ticks=[0-9]+")
A1=$(cnt "net arp ok ticks=[0-9]+")
typewait "rep 20 net ping;net arp;net stat;tcp stat;udp stat" 900
waitre "rep fin n=20 .*" 1 900 || true
rl=$(last 'rep fin n=20 .*')
echo "$rl" | grep -qE '^rep fin n=20 ticks=[0-9]+ cambios=[0-9]+ parks=[0-9]+$' || bad "rep 20 de red: [$rl]"
[ "$(cnt "net ping ok ticks=[0-9]+")" -eq $((P1 + 20)) ] || bad "rep: $(($(cnt "net ping ok ticks=[0-9]+") - P1)) net ping ok de 20"
[ "$(cnt "net arp ok ticks=[0-9]+")" -eq $((A1 + 20)) ] || bad "rep: $(($(cnt "net arp ok ticks=[0-9]+") - A1)) net arp ok de 20"
[ "$(cnt "net (ping|arp) fail .*")" = 0 ] || bad "hubo net ping/arp fail: $(clean | grep -E '^net (ping|arp) fail' | sort | uniq -c | tr '\n' '|')"
[ "$(busy)" = "$B0" ] || bad "rep de red: shell busy"
wait_traffic() {
    local i
    for i in $(seq 600); do
        local alive=0 p
        for p in $TPIDS; do kill -0 "$p" 2>/dev/null && alive=1; done
        [ "$alive" = 0 ] && break
        sleep 0.1
    done
    stop_traffic
}
wait_traffic
tcheck "tráfico durante (a)" 48 "$FA" "$TMP/ta" "$TMP/tb"
TA=$TSUM
settle
okif "(a) con wa y wb en segundo plano y 60 páginas del host a la vez: net ping, net arp, net/udp/tcp stat, udp plant y rep 20 de ping;arp;stat sin shell busy ni fail ($rl); 60 páginas ($TA), ninguna de otra zona ni colgada"

# ---- (b) exclusivos ----
for c in "net" "net up" "net down" "net hold 5" "udp test" "tcp test" "tcp fault off"; do
    want "$c" "shell busy: zonas en segundo plano" 80
done
want "net xx" "shell busy: zonas en segundo plano"
typewait "net stat" 50
win "net stat" | grep -qE '^net on 1 ' || bad "tras los exclusivos el chip no sigue prendido: $(win 'net stat' | tr '\n' '|')"
okif "(b) siguen exclusivos con zonas en segundo plano: net, net up, net down, net hold, udp test, tcp test, tcp fault (y una suborden desconocida): shell busy; el chip sigue prendido"

# ---- (c) lock hold net con tráfico ----
L0=$(lockline)
n0=$(echo "$L0" | sed -n 's/.* parks fs=[0-9]* zone=[0-9]* net=\([0-9]*\) .*/\1/p')
FC=$(tfull)
rm -f "$TMP/stop"
bgtraffic "$PA" zona-wa "$TMP/tc" 0
bgtraffic "$PB" zona-wb "$TMP/tc2" 0
sleep 0.3
typewait "lock hold net 150" 300
waitre "lock hold fin net parks=[0-9]+" 1 100 || bad "lock hold net no terminó"
sleep 1
touch "$TMP/stop"
lh=$(last 'lock hold net ticks=150 .*')
echo "$lh" | grep -qE '^lock hold net ticks=150 espera=[1-9][0-9]* pendientes=0$' || bad "(c) ninguna syscall de red esperaba LK_NET: [$lh]"
lf=$(last 'lock hold fin net parks=[0-9]+')
[ "${lf##*parks=}" -ge 1 ] 2>/dev/null || bad "(c) parks=0 durante lock hold net: [$lf]"
wait_traffic
tcheck "(c) páginas durante y después de lock hold net" 2 "$FC" "$TMP/tc" "$TMP/tc2"
TC=$TSUM
L1=$(lockline)
n1=$(echo "$L1" | sed -n 's/.* parks fs=[0-9]* zone=[0-9]* net=\([0-9]*\) .*/\1/p')
echo "$L1" | grep -qE '^lock fs=libre zone=libre net=libre con=libre .* viejos=0 bug=0 desorden=0 .* espera=0$' || bad "(c) lock tras el hold: $L1"
[ "${n1:-0}" -gt "${n0:-0}" ] || bad "(c) parks net no creció: $n0 -> $n1"
settle
okif "(c) lock hold net 150 con páginas pedidas: [$lh], [$lf]; las páginas pedidas durante el hold llegan ($TC), ninguna colgada; parks net $n0 -> $n1; todo libre, bug=0, viejos=0, desorden=0"

# ---- (d) retirar una zona cuyo proceso espera LK_NET ----
wd0=$(kv "$L1" esperas-muertas)
rm -f "$TMP/stop"
bgtraffic "$PA" zona-wa "$TMP/td" 0
sleep 0.3
typewait "lock hold net 200 zone halt wa" 400
waitre "lock hold fin net parks=[0-9]+" 2 100 || bad "(d) lock hold net ... zone halt wa no terminó"
lh=$(last 'lock hold net ticks=200 .*')
echo "$lh" | grep -qE '^lock hold net ticks=200 espera=[1-9][0-9]* pendientes=0$' || bad "(d) el httpd de wa no esperaba LK_NET: [$lh]"
has "zone halted wa pag=0" || bad "(d) falta 'zone halted wa pag=0': $(win 'lock hold net 200 zone halt wa' | tr '\n' '|')"
waitre "zone bg end wa estado=halted pag=0" 1 50 || bad "(d) falta 'zone bg end wa estado=halted pag=0'"
touch "$TMP/stop"
wait_traffic
settle
L2=$(lockline)
wd1=$(kv "$L2" esperas-muertas)
echo "$L2" | grep -qE '^lock fs=libre zone=libre net=libre con=libre .* viejos=0 bug=0 desorden=0 .* espera=0$' || bad "(d) lock tras retirar wa: $L2"
[ "${wd1:-0}" -gt "${wd0:-0}" ] || bad "(d) esperas-muertas no creció al retirar wa con su httpd esperando LK_NET: $wd0 -> $wd1"
get "$PB" "$TMP/hb" "$TMP/bb" || bad "(d) wb dejó de contestar tras retirar wa"
grep -q "<p>sitio: zona-wb</p>" "$TMP/bb" || bad "(d) wb: $(tr '\n' '|' < "$TMP/bb")"
if get "$PA" "$TMP/ha2" "$TMP/ba2"; then bad "(d) wa contestó después del halt: $(head -1 "$TMP/ha2")"; fi
okif "(d) lock hold net 200 zone halt wa con su httpd esperando LK_NET: [$lh], halted pag=0, esperas-muertas $wd0 -> $wd1; LK_NET libre, bug=0, viejos=0; wb sigue y wa no"

# ---- (e) un proceso que espera LK_NET al arrancar y sale con exit ----
typewait "lock run net 100 zone boot zr bg" 300
waitre "lock run fin net parks=[0-9]+" 1 100 || bad "(e) lock run net no terminó"
lr=$(last 'lock run net ticks=100 .*')
echo "$lr" | grep -qE '^lock run net ticks=100 espera=[1-9][0-9]* pendientes=0$' || bad "(e) zred no esperaba LK_NET: [$lr]"
lf=$(last 'lock run fin net parks=[0-9]+')
[ "${lf##*parks=}" -ge 1 ] 2>/dev/null || bad "(e) parks=0: [$lf]"
waitre "zone bg end zr estado=exited pag=0" 1 100 || bad "(e) zr no salió: $(clean | grep -E '^(zone bg end zr|zred )' | tr '\n' '|')"
zrv() { clean | sed -n "s/^zred $1=\\(-*[0-9]*\\)\$/\\1/p" | tail -1; }
for kvp in b0=0 b1=-98 b2=-99 b3=-99 b4=1 l0=0 l1=-98 l2=-99 c0=-22; do
    k=${kvp%%=*}; v=${kvp#*=}
    [ "$(zrv "$k")" = "$v" ] || bad "(e) zred en zr (10.0.2.19): $k=$(zrv "$k"), esperaba $v"
done
# zred salió en la línea siguiente a la de su bind: nunca entró con LK_NET
# del shell tomado.
nl=$(clean | grep -n -xE 'lock run fin net parks=[0-9]+' | tail -1 | cut -d: -f1)
nb=$(clean | grep -n -x 'zred b0=0' | tail -1 | cut -d: -f1)
[ -n "$nl" ] && [ -n "$nb" ] && [ "$nb" -gt "$nl" ] || bad "(e) zred b0 (línea $nb) salió antes de soltar LK_NET (línea $nl)"
settle
okif "(e) lock run net 100 zone boot zr bg: [$lr], [$lf]; zred sigue al soltarlo (b0 después de fin), su IP 10.0.2.19: b0 0, b1 -98, b2 b3 -99 (la global y la de wb), l0 0 (el 80 de su IP), l2 -99 (el 80 de wa); estado=exited pag=0"

# ---- (f) cierre ----
want "zone halt wb" "zone halted wb pag=0"
waitre "zone bg fin mem=.*" 1 100 || bad "(f) no hay zone bg fin"
settle
fin=$(last 'zone bg fin mem=.*')
echo "$fin" | grep -qx "zone bg fin mem=\([0-9]*\) antes=\1" || bad "(f) zone bg fin: [$fin]"
has "zone leak" && bad "(f) zone leak"
clean | grep -q "^user killed" && bad "(f) un proceso murió por un fallo"
L3=$(lockline)
echo "$L3" | grep -qE '^lock fs=libre zone=libre net=libre con=libre .* viejos=0 bug=0 desorden=0 .* espera=0$' || bad "(f) lock al final: $L3"
[ "$(kv "$L3" pausas)" -ge 22 ] 2>/dev/null || bad "(f) pausas=$(kv "$L3" pausas): las esperas de net ping/arp no soltaron LK_NET"
typewait "net stat" 50
nsl=$(win "net stat" | grep '^net live ' | tail -1)
NP=$(cnt "net ping ok ticks=[0-9]+"); NA=$(cnt "net arp ok ticks=[0-9]+")
[ "$nsl" = "net live arp $NA arpok $NA ping $NP pingok $NP" ] || bad "(f) net stat: [$nsl], el serial vio $NA arp ok y $NP ping ok"
typewait "tcp stat" 50
T1=$(win "tcp stat" | grep '^tcp rx ' | tail -1)
typewait "trace off" 30
typewait "trace count" 50
ptx=$(win "trace count" | awk '$1 == "probe" && $2 == "net-tx" { print $3 }')
prx=$(win "trace count" | awk '$1 == "probe" && $2 == "net-rx" { print $3 }')
tx0=$(field "$T0" tx); tx1=$(field "$T1" tx)
need=$(( tx1 - tx0 + NP + NA - 2 ))
[ -n "$ptx" ] && [ "$ptx" -ge "$need" ] || bad "(f) trace net-tx=$ptx < tcp tx $tx0->$tx1 + ping + arp con zonas ($need)"
[ -n "$prx" ] && [ "$prx" -ge $(( NP + NA - 2 )) ] || bad "(f) trace net-rx=$prx < respuestas de ping y arp con zonas ($((NP + NA - 2)))"
want "zone boot zr" "zone boot end zr estado=exited pag=0" 300
okif "(f) cierre: $fin, sin zone leak ni fallos; $L3; [$nsl]; trace net-tx=$ptx (>= $need) net-rx=$prx; el shell vuelve a arrancar zonas en primer plano"

stop_traffic
stop_qemu
icmp=$("$TCPDUMP" -nn -r "$PCAP" icmp 2>/dev/null || true)
grep -q "IP 10.0.2.15 > 10.0.2.2: ICMP echo request" <<< "$icmp" || bad "pcap: no hay eco ICMP de 10.0.2.15"
grep -q "IP 10.0.2.2 > 10.0.2.15: ICMP echo reply" <<< "$icmp" || bad "pcap: no hay respuesta al eco"
tcp=$("$TCPDUMP" -nn -r "$PCAP" tcp 2>/dev/null || true)
grep -q "IP 10.0.2.16.80 > 10.0.2.2" <<< "$tcp" || bad "pcap: no hay TCP de 10.0.2.16:80"
grep -q "IP 10.0.2.17.80 > 10.0.2.2" <<< "$tcp" || bad "pcap: no hay TCP de 10.0.2.17:80"
grep -q "IP 10.0.2.15.80 > " <<< "$tcp" && bad "pcap: una respuesta de zona salió con la IP de la global"
grep -q "IP 10.0.2.19.80 > " <<< "$tcp" && bad "pcap: zr (sin tráfico) mandó TCP"
okif "(f) pcap: eco ICMP 10.0.2.15 <-> 10.0.2.2; el TCP del 80 sale de 10.0.2.16 y 10.0.2.17, nada de 10.0.2.15:80 ni de 10.0.2.19"

if [ "$NFAIL" -gt 0 ]; then
    echo "FAIL: qemu_red04_test ($NFAIL comprobaciones)"
    exit 1
fi
echo "PASS: qemu_red04_test"
