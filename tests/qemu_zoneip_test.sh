#!/usr/bin/env bash
# ZONAS-IP: una IP por zona (shared-IP) y `zone halt` desde el shell con la
# zona en marcha (docs/zonas.md, «IP por zona» y «Zonas en segundo plano»).
#
# Un QEMU propio con una e1000 y slirp. hostfwd lleva tres puertos del host al
# 80 de tres IP del invitado: 10.0.2.16 (zona wa), 10.0.2.17 (zona wb) y
# 10.0.2.18 (ninguna zona). filter-dump guarda la captura para tcpdump.
#
#   (a) códigos que no tenían prueba propia: 58 raiz-error-fs (/zonas es un
#       archivo), 57 raiz-existe (con base), 52 programa-ilegible (program es
#       un directorio), 53 programa-mal-formado (un archivo que no es AXE).
#   (b) la clave ip: bien formada se acepta y sale en zone list; 60
#       ip-mal-formada, 61 ip-duplicada (la global y otra zona), 62
#       ip-reservada; bordes 10.0.2.15, 0.0.0.0, 255.255.255.255, 10.0.2.256,
#       10.0.2, 10.0.2.16.1, 010.0.2.16, cadena larga, vacía, letras.
#   (c) sockets por zona con zred: la IP de la zona, -98 en la misma IP, -99
#       en una ajena (la global u otra zona), -101 en una zona sin IP, -1 sin
#       las syscalls de red y -100 con la red apagada: cuatro resultados
#       distintos.
#   (d) dos zonas con httpd a la vez en segundo plano (`zone boot <z> bg`),
#       el mismo puerto 80 en dos IP: curl a cada una ve su `sitio`; la IP sin
#       zona no contesta; /estado en una zona da 503.
#   (e) zone halt desde el shell con la zona en marcha (en accept): halted,
#       pag=0, la otra sigue contestando, segundo halt 45, 67 desde el shell
#       con zonas en segundo plano (SCHED; antes 54), shell busy para un comando que arma procesos,
#       63 modo-desconocido; al final zone bg fin sin zone leak.
#   (f) el pcap: respuestas ARP del invitado por 10.0.2.16 y 10.0.2.17 (y no
#       por 10.0.2.18), y el TCP de cada zona sale con su IP de origen.
#
# Cada comprobación que falla deja una línea FAIL y la prueba sigue; termina en
# 1 si hubo alguna. Si el shell deja de contestar, termina ahí.
# Uso: tests/qemu_zoneip_test.sh [imagen]. Necesita qemu-system-x86_64, socat,
# curl y tcpdump. ZONEIP_PCAP=ruta guarda la captura y ZONEIP_SERIAL=ruta el
# serial.
set -u
IMAGE=${1:-build/lapageriaos.img}
DATA_SRC=$(dirname "$IMAGE")/data.img
if [ ! -f "$DATA_SRC" ]; then echo "FAIL: no data image $DATA_SRC"; exit 1; fi
SOCAT=$(command -v socat) || { echo "FAIL: falta socat"; exit 1; }
CURL=$(command -v curl) || { echo "FAIL: falta curl"; exit 1; }
TCPDUMP=$(command -v tcpdump) || { echo "FAIL: falta tcpdump"; exit 1; }
TMP=$(mktemp -d); MON=$TMP/mon.sock; SERIAL=$TMP/serial.log
DATA=$TMP/data.img
BOOT=$TMP/boot.img
PCAP=$TMP/red.pcap
cp "$IMAGE" "$BOOT"
QPID=""
PA=0; PB=0; PC=0
NFAIL=0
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
trap 'stop_qemu; if [ -n "${ZONEIP_PCAP:-}" ] && [ -f "$PCAP" ]; then cp "$PCAP" "$ZONEIP_PCAP"; fi; if [ -n "${ZONEIP_SERIAL:-}" ]; then tr -d "\r" < "$SERIAL" > "$ZONEIP_SERIAL"; fi; rm -rf "$TMP"' EXIT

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
# okif <texto>: `ok` si ninguna comprobación falló desde el okif anterior; si
# no, una línea FAIL con el texto de la sección.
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
        PC=$((PA + 2))
        : > "$SERIAL"
        rm -f "$MON" "$PCAP"
        qemu-system-x86_64 -cpu qemu64 -drive format=raw,file="$BOOT" \
            -drive file="$DATA",format=raw,if=ide,index=1 \
            -display none -no-reboot \
            -nic none -netdev "user,id=n0,hostfwd=tcp:127.0.0.1:$PA-10.0.2.16:80,hostfwd=tcp:127.0.0.1:$PB-10.0.2.17:80,hostfwd=tcp:127.0.0.1:$PC-10.0.2.18:80" \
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
count() { tr -d '\r' < "$SERIAL" | grep -cx "$1" || true; }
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
    tr -d '\r' < "$SERIAL" | awk -v c="lapageria> $1" '
        $0 == c { buf = ""; cap = 1; next }
        cap && /^lapageria> / { cap = 0 }
        cap { buf = buf $0 "\n" }
        END { printf "%s", buf }'
}
# want <comando> <línea exacta> [décimas]: corre el comando y exige la línea.
want() {
    typewait "$1" "${3:-50}"
    win "$1" | grep -qx "$2" || bad "'$1' debía dar '$2': $(win "$1" | tr '\n' '|')"
}
# mf <archivo> <línea>...: un manifiesto nuevo, una línea por `fs append`.
mf() {
    local f=$1 l
    shift
    typewait "fs rm $f" 30
    for l in "$@"; do
        typewait "fs append $f $l" 30
    done
}
# rej <archivo> <código> <nombre> <línea>...: manifiesto que zone create rechaza.
rej() {
    local f=$1 code=$2 slug=$3
    shift 3
    mf "$f" "$@"
    want "zone create $f" "zone fail $code $slug"
}
# Línea `zone list` de la zona $1.
zl() { typewait "zone list" 30; win "zone list" | grep "^zone list [0-9]* $1 "; }
# zred: valor de la etiqueta $2 en la salida del comando $1.
zv() { win "$1" | sed -n "s/^zred $2=\\(-*[0-9]*\\)\$/\\1/p" | tail -1; }
# Espera a que el prompt deje de moverse (una zona en segundo plano escribió y
# el shell lo volvió a mostrar).
settle() {
    local a b i
    for i in $(seq 20); do
        a=$(prompts); sleep 0.3; b=$(prompts)
        [ "$a" = "$b" ] && return 0
    done
}
# get <puerto> <archivo de cabeceras> <archivo de cuerpo> [ruta]: 0 si contestó.
get() { : > "$2"; : > "$3"; "$CURL" -s -0 --max-time 6 -D "$2" -o "$3" "http://127.0.0.1:$1${4:-/}"; }
status_of() { head -1 "$1" | tr -d '\r'; }

start_qemu
for _ in $(seq 150); do grep -q "lapageria> " "$SERIAL" 2>/dev/null && break; sleep 0.2; done
grep -q "lapageria> " "$SERIAL" || fail "no shell prompt"

typewait "fs format" 50
want "tcp plant" "tcp plant ok" 80
want "zone red" "zone red plant ok"
typewait "fs mkdir /m" 30

# ---- (a) 58: el fs no puede crear la raíz (/zonas/r58 es un archivo) ----
typewait "fs mkdir /zonas" 30
typewait "fs write /zonas/r58 x" 30
rej /m/r58 58 raiz-error-fs "name=r58" "program=zred"
okif "(a) /zonas/r58 es un archivo: zone create da 58 raiz-error-fs (el fs no pudo crear el directorio raíz)"

# ---- (b) la clave ip: bordes ----
rej /m/i1 61 ip-duplicada "name=i1" "program=zred" "ip=10.0.2.15"
rej /m/i2 62 ip-reservada "name=i2" "program=zred" "ip=0.0.0.0"
rej /m/i3 62 ip-reservada "name=i3" "program=zred" "ip=255.255.255.255"
rej /m/i4 62 ip-reservada "name=i4" "program=zred" "ip=127.0.0.1"
rej /m/i5 62 ip-reservada "name=i5" "program=zred" "ip=224.0.0.1"
rej /m/i6 62 ip-reservada "name=i6" "program=zred" "ip=10.0.2.2"
rej /m/i7 60 ip-mal-formada "name=i7" "program=zred" "ip=10.0.2.256"
rej /m/i8 60 ip-mal-formada "name=i8" "program=zred" "ip=10.0.2"
rej /m/i9 60 ip-mal-formada "name=i9" "program=zred" "ip=10.0.2.16.1"
rej /m/ia 60 ip-mal-formada "name=ia" "program=zred" "ip=010.0.2.16"
rej /m/ib 60 ip-mal-formada "name=ib" "program=zred" "ip=10.0.2.1600000000000"
rej /m/ic 60 ip-mal-formada "name=ic" "program=zred" "ip="
rej /m/id 60 ip-mal-formada "name=id" "program=zred" "ip=10.0.2.a"
rej /m/ie 60 ip-mal-formada "name=ie" "program=zred" "ip=10..2.16"
okif "(b) ip: 10.0.2.15 (la global) 61; 0.0.0.0, 255.255.255.255, 127.0.0.1, 224.0.0.1, 10.0.2.2 (la puerta) 62; 10.0.2.256, 10.0.2, 10.0.2.16.1, 010.0.2.16, 22 bytes, vacía, letras, octeto vacío 60"

# Zonas de la prueba. wa y wb: httpd con IP propia. zr: zred con IP; zn: zred
# sin IP; zd: zred con IP pero sin las syscalls de red.
NET="syscalls=1,5,7,12,13,14,15,17,18,19,20,21,22,28"
mf /m/wa "name=wa" "program=httpd" "mem=32" "ip=10.0.2.16" "$NET"
want "zone create /m/wa" "zone created 1 wa defined"
mf /m/wb "name=wb" "program=httpd" "mem=32" "ip=10.0.2.17" "$NET"
want "zone create /m/wb" "zone created 2 wb defined"
rej /m/wc 61 ip-duplicada "name=wc" "program=httpd" "ip=10.0.2.16"
mf /m/zr "name=zr" "program=zred" "mem=32" "ip=10.0.2.19" "$NET"
want "zone create /m/zr" "zone created 3 zr defined"
mf /m/zn "name=zn" "program=zred" "mem=32" "$NET"
want "zone create /m/zn" "zone created 4 zn defined"
mf /m/zd "name=zd" "program=zred" "mem=32" "ip=10.0.2.20"
want "zone create /m/zd" "zone created 5 zd defined"
zl wa | grep -qx "zone list 1 wa estado=defined mem=0/32 max=0 cpu=0/20 ticks=0/- prog=httpd ip=10.0.2.16" || bad "zone list wa: $(zl wa)"
zl wb | grep -q " ip=10.0.2.17$" || bad "zone list wb: $(zl wb)"
zl zn | grep -q " ip=-$" || bad "zone list zn: $(zl zn)"
typewait "zone list" 30
win "zone list" | grep -qx "zone list 0 global estado=global .* prog=- ip=10.0.2.15" || bad "zone list global: $(win 'zone list' | tr '\n' '|')"
okif "(b) ip=10.0.2.16 y 10.0.2.17 aceptadas (zone list ip=...); la misma IP en otra zona 61; zona sin ip: ip=-; la global ip=10.0.2.15"

# ---- (a) 52, 53, 57 ----
typewait "fs mkdir /dirx" 30
mf /m/p52 "name=p52" "program=dirx"
want "zone create /m/p52" "zone created 6 p52 defined"
want "zone boot p52" "zone fail 52 programa-ilegible"
typewait "fs write /basura no-es-un-axe" 30
typewait "zone destroy p52" 30
mf /m/p53 "name=p53" "program=basura"
want "zone create /m/p53" "zone created 6 p53 defined"
want "zone boot p53" "zone fail 53 programa-mal-formado"
typewait "zone destroy p53" 30
typewait "fs mkdir /img" 30
typewait "fs mkdir /zonas/p57" 30
mf /m/p57 "name=p57" "program=zred" "base=/img"
want "zone create /m/p57" "zone fail 57 raiz-existe"
okif "(a) program es un directorio: 52 programa-ilegible; un archivo que no es AXE: 53 programa-mal-formado; base con /zonas/<nombre> ya creado: 57 raiz-existe"

# ---- (c) sockets por zona, con la red apagada y prendida ----
typewait "zone boot zr" 300
[ "$(zv "zone boot zr" b0)" = -100 ] || bad "zred en zr sin net up: b0=$(zv "zone boot zr" b0), esperaba -100: $(win 'zone boot zr' | tr '\n' '|')"
[ "$(zv "zone boot zr" l0)" = -100 ] || bad "zred en zr sin net up: l0=$(zv "zone boot zr" l0)"
okif "(c) red apagada: bind y listen de una zona con IP dan -100"
want "net up" "net up ok" 150
typewait "zone boot zr" 300
w="zone boot zr"
for kv in b0=0 b1=-98 b2=-99 b3=-99 b4=1 l0=0 l1=-98 l2=-99 c0=-22; do
    k=${kv%%=*}; v=${kv#*=}
    [ "$(zv "$w" "$k")" = "$v" ] || bad "zred en zr (10.0.2.19): $k=$(zv "$w" "$k"), esperaba $v"
done
win "$w" | grep -qx "zone boot end zr estado=exited pag=0" || bad "zone boot zr: $(win "$w" | tr '\n' '|')"
okif "(c) zona con IP: bind 0, mismo puerto -98, 10.0.2.15 y 10.0.2.17 -99, su IP explícita 1; listen 80 0, otra vez -98, 10.0.2.16:80 -99"
typewait "zone boot zn" 300
w="zone boot zn"
for k in b0 b1 b2 b3 b4 l0 l1 l2 c0; do
    [ "$(zv "$w" "$k")" = -101 ] || bad "zred en zn (sin IP): $k=$(zv "$w" "$k"), esperaba -101"
done
okif "(c) zona sin IP: bind, listen y connect dan -101 (zona sin IP), aunque la red está prendida"
typewait "zone boot zd" 300
w="zone boot zd"
for k in b0 b2 l0 c0; do
    [ "$(zv "$w" "$k")" = -1 ] || bad "zred en zd (sin las syscalls de red): $k=$(zv "$w" "$k"), esperaba -1"
done
okif "(c) zona con IP sin las syscalls de red en su manifiesto: -1 (negación). -1, -99, -100 y -101 son cuatro resultados distintos"

# ---- (d) dos zonas con httpd a la vez, en segundo plano ----
typewait "fs write /zonas/wa/sitio zona-wa" 30
typewait "fs write /zonas/wb/sitio zona-wb" 30
want "zone boot wa xx" "zone fail 63 modo-desconocido"
want "zone boot wa bg" "zone boot bg wa pid=1"
waitcount "httpd listen 80" 1 100 || bad "wa: no hay 'httpd listen 80'"
settle
want "zone boot wb bg" "zone boot bg wb pid=2"
waitcount "httpd listen 80" 2 100 || bad "wb: no hay el segundo 'httpd listen 80'"
settle
zl wa | grep -q "^zone list 1 wa estado=running .* ip=10.0.2.16$" || bad "zone list wa en marcha: $(zl wa)"
zl wb | grep -q "^zone list 2 wb estado=running .* ip=10.0.2.17$" || bad "zone list wb en marcha: $(zl wb)"
get "$PA" "$TMP/ha" "$TMP/ba" || bad "curl a 10.0.2.16 (wa) no contestó"
[ "$(status_of "$TMP/ha")" = "HTTP/1.0 200 OK" ] || bad "wa: $(status_of "$TMP/ha")"
grep -q "<p>sitio: zona-wa</p>" "$TMP/ba" || bad "wa: la página no dice sitio: zona-wa: $(tr '\n' '|' < "$TMP/ba")"
get "$PB" "$TMP/hb" "$TMP/bb" || bad "curl a 10.0.2.17 (wb) no contestó"
[ "$(status_of "$TMP/hb")" = "HTTP/1.0 200 OK" ] || bad "wb: $(status_of "$TMP/hb")"
grep -q "<p>sitio: zona-wb</p>" "$TMP/bb" || bad "wb: la página no dice sitio: zona-wb: $(tr '\n' '|' < "$TMP/bb")"
if get "$PC" "$TMP/hc" "$TMP/bc"; then bad "10.0.2.18 (sin zona) contestó: $(status_of "$TMP/hc")"; fi
get "$PA" "$TMP/he" "$TMP/be" /estado || bad "curl /estado a wa no contestó"
[ "$(status_of "$TMP/he")" = "HTTP/1.0 503 Service Unavailable" ] || bad "/estado en wa: $(status_of "$TMP/he")"
grep -q "syscall 7 = -13" "$TMP/be" || bad "/estado en wa: $(cat "$TMP/be")"
waitcount "httpd 503 GET /estado" 1 50 || bad "falta 'httpd 503 GET /estado'"
settle
okif "(d) wa (10.0.2.16) y wb (10.0.2.17) con httpd en el 80 a la vez: 200 con sitio: zona-wa y sitio: zona-wb; 10.0.2.18 no contesta; /estado en wa 503"

# ---- (e) el shell con las zonas en marcha, y zone halt ----
# SCHED: sin bg, con zonas en segundo plano vivas: 67 (antes 54). Con bg ya no
# falla (hay 8 ranuras); la tabla llena (66) la prueba tests/qemu_sched_test.sh.
want "zone boot zr" "zone fail 67 zonas-en-segundo-plano"
want "exec zred" "shell busy: zonas en segundo plano"
want "zone halt wa" "zone halted wa pag=0"
win "zone halt wa" | grep -qx "zone bg end wa estado=halted pag=0" || bad "zone halt wa sin 'zone bg end wa estado=halted pag=0': $(win 'zone halt wa' | tr '\n' '|')"
zl wa | grep -q "^zone list 1 wa estado=halted mem=0/32 " || bad "zone list wa tras halt: $(zl wa)"
zl wb | grep -q "^zone list 2 wb estado=running " || bad "zone list wb tras halt de wa: $(zl wb)"
get "$PB" "$TMP/hb2" "$TMP/bb2" || bad "wb dejó de contestar tras el halt de wa"
grep -q "<p>sitio: zona-wb</p>" "$TMP/bb2" || bad "wb tras el halt de wa: $(tr '\n' '|' < "$TMP/bb2")"
if get "$PA" "$TMP/ha2" "$TMP/ba2"; then bad "wa contestó después del halt: $(status_of "$TMP/ha2")"; fi
settle
want "zone halt wa" "zone fail 45 zona-no-corre"
okif "(e) zone halt wa desde el shell con httpd en accept: halted, pag=0; wb sigue contestando y wa no; segundo halt 45; zone boot sin bg con zonas en segundo plano da 67; exec: shell busy"
want "zone boot wa bg" "zone boot bg wa pid=1"
waitcount "httpd listen 80" 3 100 || bad "wa otra vez: no hay el tercer 'httpd listen 80'"
settle
get "$PA" "$TMP/ha3" "$TMP/ba3" || bad "wa arrancada otra vez no contestó"
grep -q "<p>sitio: zona-wa</p>" "$TMP/ba3" || bad "wa otra vez: $(tr '\n' '|' < "$TMP/ba3")"
settle
want "zone halt wb" "zone halted wb pag=0"
want "zone halt wa" "zone halted wa pag=0"
settle
has "zone bg end wb estado=halted pag=0" || bad "falta 'zone bg end wb estado=halted pag=0'"
fin=$(tr -d '\r' < "$SERIAL" | grep '^zone bg fin mem=' | tail -1)
echo "$fin" | grep -qx "zone bg fin mem=\([0-9]*\) antes=\1" || bad "zone bg fin: [$fin]"
has "zone leak" && bad "zone leak"
has "user killed.*" && bad "un proceso murió por un fallo"
want "zone boot zr" "zone boot end zr estado=exited pag=0" 300
okif "(e) wa vuelve a arrancar en segundo plano y contesta; halt de wb y de wa seguidos: $fin, sin zone leak; el shell vuelve a arrancar zonas en primer plano"

# ---- (f) la captura ----
stop_qemu
arp=$("$TCPDUMP" -nn -r "$PCAP" arp 2>/dev/null || true)
echo "$arp" | grep -q "Reply 10.0.2.16 is-at" || bad "pcap: no hay ARP reply por 10.0.2.16: $(echo "$arp" | tr '\n' '|')"
echo "$arp" | grep -q "Reply 10.0.2.17 is-at" || bad "pcap: no hay ARP reply por 10.0.2.17"
echo "$arp" | grep -q "Reply 10.0.2.18 is-at" && bad "pcap: el invitado contestó ARP por 10.0.2.18 (sin zona)"
tcp=$("$TCPDUMP" -nn -r "$PCAP" tcp 2>/dev/null || true)
echo "$tcp" | grep -q "IP 10.0.2.16.80 > 10.0.2.2" || bad "pcap: no hay TCP de 10.0.2.16:80"
echo "$tcp" | grep -q "IP 10.0.2.17.80 > 10.0.2.2" || bad "pcap: no hay TCP de 10.0.2.17:80"
echo "$tcp" | grep -q "IP 10.0.2.18.80 > " && bad "pcap: algo salió de 10.0.2.18"
echo "$tcp" | grep -q "IP 10.0.2.15.80 > " && bad "pcap: una respuesta de zona salió con la IP de la global"
okif "(f) pcap: ARP reply del invitado por 10.0.2.16 y 10.0.2.17 y no por 10.0.2.18; el TCP del 80 sale de 10.0.2.16 y de 10.0.2.17, nada de 10.0.2.18 ni de 10.0.2.15:80"

if [ "$NFAIL" -gt 0 ]; then
    echo "FAIL: qemu_zoneip_test ($NFAIL comprobaciones)"
    exit 1
fi
echo "PASS: qemu_zoneip_test"
