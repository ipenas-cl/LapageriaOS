#!/usr/bin/env bash
# HTTP-03: httpd concurrente con accept() + fork() (src/user/httpd.lap). Su
# propio QEMU, con hostfwd de tres puertos del host: al 80 del invitado (la
# zona global, `exec httpd`), al 80 de 10.0.2.16 (zona hz) y al 80 de
# 10.0.2.17 (zona hq).
#
# Antes de `exec httpd`: /www/index.html, /www/hola.txt, /www/sub/a.txt, un
# secreto en /etc/zonas; `exec fwait` (ver F0 abajo), `ps` sin procesos y `fork cow`
# (marcos libres F0, compartidos) para comparar al final.
#
#   (a) cliente lento: abre una conexión y manda solo la primera línea de la
#       petición; mientras la retiene (4 s), un segundo cliente pide /,
#       /zonas y /hola.txt (curl con --max-time 2 cada uno) y recibe 200 con
#       el cuerpo exacto, y el lento sigue esperando; después el lento
#       completa su petición y recibe 200 /hola.txt. En la base (8707278,
#       una conexión a la vez) el segundo cliente queda detrás del lento: FAIL
#   (b) ráfaga: 6 curl a la vez (más una conexión muda que el hijo cierra a
#       los 5 s sin contestar): todos 200 con el cuerpo exacto
#   (c) rutas malas y escape: 400 (.., %2e, '\', //, consulta en /www), 403
#       (/sub, directorio), 404 (/noexiste, /etc/zonas sin el secreto), 501
#       (POST, con Allow) y HEAD / sin cuerpo: códigos distintos
#   (d) /estado después de todo: la memoria libre es la misma que antes de
#       (a) (ningún marco de los hijos ni de sus copias COW quedó tomado) y
#       peticiones = las respuestas que vio el host
#   (e) a los 60 s sin conexiones: `httpd hijos fork=N recogidos=N vivos=0
#       ... muertos=0 en-linea=0 forkfail=0` y `httpd fin peticiones=M`; exec
#       ok; `ps` sin procesos ni zombis; `net socks` en cero; `fork cow` con
#       los mismos marcos libres F0 y compartidos que antes de exec; `lock`
#       limpio; `tcp stat` used 0
#   (f) zona hz (manifiesto con la 29 y la 31, procs=6, IP 10.0.2.16, en
#       segundo plano): httpd en modo fork; cliente lento y /hola.txt de su
#       /www y / a la vez; ráfaga de 6; después de la ráfaga, desde el shell:
#       `ps` con un solo proceso de la zona (el padre) y ningún zombi, `net
#       socks` con solo el escuchador (held=1 refs=1 fds=1); `zone halt`:
#       pag=0, `ps` vacío, `net socks` en cero, marcos libres como antes de
#       boot, `lock` limpio
#   (g) zona hq (la 29 y la 31, pero procs=1, IP 10.0.2.17): fork da
#       FORK_E_NPROC (-43) y httpd atiende en línea: 200 con el cuerpo exacto,
#       `httpd fork -43 en linea`; halt pag=0, `net socks` en cero
#
# Uso: tests/qemu_http03_test.sh [imagen]. Necesita qemu-system-x86_64, socat, curl.
set -u
IMAGE=${1:-build/lapageriaos.img}
DATA_SRC=$(dirname "$IMAGE")/data.img
if [ ! -f "$DATA_SRC" ]; then echo "FAIL: no data image $DATA_SRC"; exit 1; fi
SOCAT=$(command -v socat) || { echo "FAIL: falta socat"; exit 1; }
CURL=$(command -v curl) || { echo "FAIL: falta curl"; exit 1; }
TMP=$(mktemp -d); MON=$TMP/mon.sock; SERIAL=$TMP/serial.log
DATA=$TMP/data.img
QPID=""
HPORT=0
ZPORT=0
QPORT=0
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
cleanup() {
    jobs -p | while read -r j; do [ "$j" = "${QPID:-}" ] || kill "$j" 2>/dev/null || true; done
    stop_qemu
    rm -rf "$TMP"
}
trap cleanup EXIT

fail() {
    echo "FAIL: $*"
    echo "--- serial ---"
    tr -d '\r' < "$SERIAL" 2>/dev/null | tail -80 || true
    exit 1
}

start_qemu() {
    local try
    for try in 1 2 3 4 5 6; do
        HPORT=$((20000 + RANDOM % 20000))
        ZPORT=$((HPORT + 1))
        QPORT=$((HPORT + 2))
        : > "$SERIAL"
        rm -f "$MON"
        qemu-system-x86_64 -cpu qemu64 -drive format=raw,file="$IMAGE" \
            -drive file="$DATA",format=raw,if=ide,index=1 \
            -display none -no-reboot \
            -nic none -netdev "user,id=n0,hostfwd=tcp:127.0.0.1:$HPORT-:80,hostfwd=tcp:127.0.0.1:$ZPORT-10.0.2.16:80,hostfwd=tcp:127.0.0.1:$QPORT-10.0.2.17:80" \
            -device e1000,netdev=n0 \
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
    for ((i = 0; i < ${#s}; i++)); do
        c=${s:i:1}
        case "$c" in
            " ") k=spc ;; "-") k=minus ;; "/") k=slash ;; ".") k=dot ;; "=") k=equal ;;
            "<") k=shift-comma ;; ">") k=shift-dot ;; "_") k=shift-minus ;; ",") k=comma ;;
            *) k=$c ;;
        esac
        mon "sendkey $k"
    done
    mon "sendkey ret"
    sleep 0.3
}
clean() { tr -d '\r' < "$SERIAL"; }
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
has() { clean | grep -qx -- "$1"; }
count() { clean | grep -cx -- "$1" || true; }
countre() { clean | grep -cxE -- "$1" || true; }
waitcount() {
    local want=$1 n=$2 i
    for i in $(seq "$3"); do
        if [ "$(count "$want")" -ge "$n" ]; then return 0; fi
        sleep 0.1
    done
    fail "line '$want' x$n"
}
waitre() {
    local want=$1 n=$2 i
    for i in $(seq "$3"); do
        if [ "$(countre "$want")" -ge "$n" ]; then return 0; fi
        sleep 0.1
    done
    fail "line /$want/ x$n"
}
# Lo que imprimió el último `$1` del shell (hasta el próximo prompt).
win() {
    clean | awk -v c="lapageria> $1" '
        $0 == c { buf = ""; cap = 1; next }
        cap && /^lapageria> / { cap = 0 }
        cap { buf = buf $0 "\n" }
        END { printf "%s", buf }'
}
ok() {
    typewait "$1" 80
    has "$2" || fail "'$1': falta la línea '$2'"
}
mf() {
    local m=$1 l
    shift
    typewait "fs rm $m" 30
    for l in "$@"; do ok "fs append $m $l" "fs append ok"; done
}
status_of() { head -1 "$1" | tr -d '\r'; }
header_of() { tr -d '\r' < "$1" | awk -v k="$2" 'NR > 1 && $0 == "" { exit } index($0, k ": ") == 1 { print substr($0, length(k) + 3) }'; }
body_len() {
    local t h
    t=$(wc -c < "$1")
    h=$(LC_ALL=C awk 'BEGIN { h = -1 } { n += length($0) + 1; if (h < 0 && ($0 == "\r" || $0 == "")) h = n } END { print h }' "$1")
    [ "$h" -ge 0 ] || { echo -1; return; }
    echo $((t - h))
}
# Cuerpo de una respuesta cruda (todo después de la línea en blanco).
body_of() { LC_ALL=C awk 'b { print } !b && ($0 == "\r" || $0 == "") { b = 1 }' "$1" | tr -d '\r'; }
raw() { printf "$1" | "$SOCAT" -t8 - TCP:127.0.0.1:"$PORT" > "$2" 2>/dev/null; }
# get <ruta> <prefijo> [max]: curl -0 con plazo; cabeceras en $2.h, cuerpo en $2.b.
get() { "$CURL" -s -0 --path-as-is --max-time "${3:-10}" -D "$2.h" -o "$2.b" "http://127.0.0.1:$PORT$1"; }
expect_get() {
    get "$1" "$TMP/g" "${4:-10}" || fail "GET $1: curl no terminó en ${4:-10} s (rc=$?)"
    [ "$(status_of "$TMP/g.h")" = "$2" ] || fail "GET $1: esperaba [$2], llegó [$(status_of "$TMP/g.h")] ($(tr '\n' '|' < "$TMP/g.b" | head -c 300))"
    [ "$(header_of "$TMP/g.h" Content-Type)" = "$3" ] || fail "GET $1: Content-Type [$(header_of "$TMP/g.h" Content-Type)]"
    [ "$(header_of "$TMP/g.h" Content-Length)" = "$(wc -c < "$TMP/g.b" | tr -d ' ')" ] || fail "GET $1: Content-Length $(header_of "$TMP/g.h" Content-Length), cuerpo $(wc -c < "$TMP/g.b")"
}
body_is() {
    printf '%s' "$1" > "$TMP/want"
    cmp -s "$TMP/want" "${2:-$TMP/g.b}" || fail "cuerpo: esperaba [$1], llegó [$(tr '\n' '|' < "${2:-$TMP/g.b}" | head -c 300)]"
}
field() { tr -d '\r' < "$1" | awk -v k="$2" '$1 == k { print $2 }'; }
# net socks: campo f (udp) o tcp.f.
SL=""
socks() { typewait "net socks" 30; SL=$(win "net socks" | grep "^net socks " | tail -1); }
sfield() {
    local l=$1 f=$2 part
    case "$f" in
        tcp.*) part=${l#* tcp }; f=${f#tcp.} ;;
        *) part=${l#net socks udp }; part=${part%% tcp *} ;;
    esac
    printf '%s\n' "$part" | tr ' ' '\n' | sed -n "s/^$f=//p" | head -1
}
socks_zero() {
    local f
    socks
    for f in used refs fds bad tcp.held tcp.refs tcp.fds tcp.bad; do
        [ "$(sfield "$SL" "$f")" = 0 ] || fail "$1: net socks $f=$(sfield "$SL" "$f") (esperaba 0): $SL"
    done
}
# Procesos de `ps` (sin la línea `ps switch`).
ps_procs() { typewait "ps" 30; win "ps" | grep '^ps [0-9]' || true; }
cowline() { typewait "fork cow" 30; win "fork cow" | grep '^fork cow free=' | tail -1; }
cowf() { echo "$1" | tr ' ' '\n' | sed -n "s/^$2=//p"; }
lock_clean() {
    typewait "lock" 30
    local lk
    lk=$(clean | grep '^lock fs=' | tail -1)
    echo "$lk" | grep -q '^lock fs=libre zone=libre net=libre ' || fail "$1: lock [$lk]"
    echo "$lk" | grep -q ' viejos=0 bug=0 desorden=0 ' || fail "$1: lock [$lk]"
}
tcp_used0() {
    local u
    for _ in $(seq 60); do
        typewait "tcp stat" 30
        u=$(clean | grep '^tcp rx ' | tail -1 | tr ' ' '\n' | grep -A1 -x used | tail -1)
        [ "$u" = 0 ] && return 0
        sleep 0.5
    done
    fail "$1: tcp stat used=$u"
}

# slow <ruta> <salida> <segundos>: conexión que manda la primera línea, la
# retiene <segundos> y después termina la petición. Deja el pid en SPID.
slow() {
    { printf 'GET %s HTTP/1.0\r\n' "$1"; sleep "$3"; printf 'Host: lento\r\n\r\n'; sleep 3; } \
        | "$SOCAT" -t8 - TCP:127.0.0.1:"$PORT" > "$2" 2>/dev/null &
    SPID=$!
}
# El lento sigue retenido: su socat vive y no recibió nada.
slow_held() { kill -0 "$SPID" 2>/dev/null && [ ! -s "$1" ]; }
# burst <n> <ruta>...: n curl a la vez, rutas en rueda; códigos en $TMP/bN.c.
burst() {
    local n=$1 i p pids=""
    shift
    local paths=("$@")
    for ((i = 0; i < n; i++)); do
        p=${paths[$((i % ${#paths[@]}))]}
        echo "$p" > "$TMP/b$i.p"
        "$CURL" -s -0 --max-time 15 -o "$TMP/b$i.b" -w '%{http_code}' "http://127.0.0.1:$PORT$p" > "$TMP/b$i.c" 2>/dev/null &
        pids="$pids $!"
    done
    for p in $pids; do wait "$p" 2>/dev/null || true; done
}
# burst_body <i> <cuerpo>: la petición i de la ráfaga fue 200 con ese cuerpo.
burst_ok() {
    [ "$(cat "$TMP/b$1.c")" = 200 ] || fail "ráfaga $1 ($(cat "$TMP/b$1.p")): código [$(cat "$TMP/b$1.c")]"
    body_is "$2" "$TMP/b$1.b"
}

SECRET=secretoetc
INDEX='<h1>hola desde www http03</h1>'
HOLA='hola mundo desde www'
SUBA='sub a'
ZHOLA='hola de la zona hz'
QHOLA='hola de la zona hq'
PORT=0

start_qemu
for _ in $(seq 150); do grep -q "lapageria> " "$SERIAL" 2>/dev/null && break; sleep 0.2; done
grep -q "lapageria> " "$SERIAL" || fail "no shell prompt"
PORT=$HPORT

ok "fs format" "fs format ok"
ok "fs mkdir /www" "fs mkdir ok"
ok "fs write /www/index.html $INDEX" "fs write ok"
ok "fs write /www/hola.txt $HOLA" "fs write ok"
ok "fs mkdir /www/sub" "fs mkdir ok"
ok "fs write /www/sub/a.txt $SUBA" "fs write ok"
ok "fs mkdir /etc" "fs mkdir ok"
ok "fs mkdir /m" "fs mkdir ok"
ok "fs write /etc/zonas $SECRET" "fs write ok"
ok "tcp plant" "tcp plant ok"
typewait "net up" 150
has "net up ok" || fail "net up"
# El primer proceso del arranque toma para siempre 2 marcos: la PDPT y la PD
# compartidas de la mitad del kernel (shared_init, sched.lap). `exec fwait`
# (fork y wait, de `fork plant`) los toma antes de medir F0.
typewait "fork plant" 400
has "fork plant ok" || fail "fork plant"
typewait "exec fwait" 300
has "fwait after=-60 rdx=-1" || fail "exec fwait"
[ -z "$(ps_procs)" ] || fail "ps antes de exec: $(ps_procs | tr '\n' '|')"
C0=$(cowline)
F0=$(cowf "$C0" free); S0=$(cowf "$C0" shared)
[ -n "$F0" ] && [ -n "$S0" ] || fail "fork cow: [$C0]"

typeline "exec httpd"
waitcount "httpd listen 80" 1 100
NRESP=0

# /estado antes de todo: la memoria libre con httpd y un hijo.
expect_get /estado "HTTP/1.0 200 OK" "text/plain; charset=utf-8"
NRESP=$((NRESP + 1))
M0=$(field "$TMP/g.b" mem_libre_paginas)
[ -n "$M0" ] || fail "/estado sin mem_libre_paginas: $(tr '\n' '|' < "$TMP/g.b")"

# (a) Cliente lento contra un cliente concurrente.
slow /hola.txt "$TMP/slow" 4
sleep 1
slow_held "$TMP/slow" || fail "(a) el cliente lento no quedó retenido"
expect_get / "HTTP/1.0 200 OK" "text/html; charset=utf-8" 2
body_is "$INDEX"
NRESP=$((NRESP + 1))
expect_get /zonas "HTTP/1.0 200 OK" "text/plain; charset=utf-8" 2
NRESP=$((NRESP + 1))
[ "$(field "$TMP/g.b" zonas_vivas)" = 1 ] || fail "(a) /zonas: $(tr '\n' '|' < "$TMP/g.b")"
[ "$(wc -l < "$TMP/g.b" | tr -d ' ')" = 2 ] || fail "(a) /zonas: $(tr '\n' '|' < "$TMP/g.b")"
grep -qx 'zona 0 global estado=global pag=0/- max=0 proc=[0-9]*/[0-9]* niega=0 fuga=0 cpu=[0-9]*/20 ticks=[0-9]* tope=- ip=10\.0\.2\.15 bg=0' "$TMP/g.b" \
    || grep -qx 'zona 0 global estado=global pag=0/- .*' "$TMP/g.b" || fail "(a) /zonas sin la global: $(tr '\n' '|' < "$TMP/g.b")"
ZL=$(grep '^zona 0 ' "$TMP/g.b")
expect_get /hola.txt "HTTP/1.0 200 OK" "text/plain; charset=utf-8" 2
body_is "$HOLA"
NRESP=$((NRESP + 1))
slow_held "$TMP/slow" || fail "(a) el cliente lento ya no estaba retenido cuando terminó el concurrente: la prueba no mostró concurrencia"
wait "$SPID" 2>/dev/null || true
[ "$(status_of "$TMP/slow")" = "HTTP/1.0 200 OK" ] || fail "(a) cliente lento: [$(status_of "$TMP/slow")]"
[ "$(body_of "$TMP/slow")" = "$HOLA" ] || fail "(a) cliente lento: cuerpo [$(body_of "$TMP/slow")]"
NRESP=$((NRESP + 1))
echo "ok   (a) cliente lento retenido 4 s; mientras tanto /, /zonas ([$ZL]) y /hola.txt: 200 con el cuerpo exacto en menos de 2 s cada uno; después el lento: 200 /hola.txt"

# (b) Ráfaga de 6 curl a la vez y una conexión muda.
"$SOCAT" -t10 -T10 /dev/null TCP:127.0.0.1:"$PORT",shut-none > "$TMP/mudo" 2>/dev/null &
MPID=$!
sleep 0.3
burst 6 / /hola.txt /sub/a.txt
for i in 0 3; do burst_ok $i "$INDEX"; done
for i in 1 4; do burst_ok $i "$HOLA"; done
for i in 2 5; do burst_ok $i "$SUBA"; done
NRESP=$((NRESP + 6))
wait "$MPID" 2>/dev/null || true
[ ! -s "$TMP/mudo" ] || fail "(b) la conexión muda recibió respuesta"
echo "ok   (b) ráfaga de 6 curl a la vez (/, /hola.txt, /sub/a.txt): todos 200 con el cuerpo exacto; la conexión muda se cerró sin respuesta"

# (c) Rutas malas y escape: 400, 403, 404, 501 y HEAD.
for p in '/../etc/zonas' '/..' '/%%2e%%2e/etc/zonas' '/a\\b' '//' '/sub//a.txt' '/hola.txt?x=1' '/.hola'; do
    raw "GET $p HTTP/1.0\r\n\r\n" "$TMP/r"
    [ "$(status_of "$TMP/r")" = "HTTP/1.0 400 Bad Request" ] || fail "(c) GET $p: [$(status_of "$TMP/r")]"
    grep -q "$SECRET\|hola mundo" "$TMP/r" && fail "(c) GET $p trae contenido"
    NRESP=$((NRESP + 1))
done
expect_get /sub "HTTP/1.0 403 Forbidden" "text/plain; charset=utf-8"
NRESP=$((NRESP + 1))
expect_get /noexiste "HTTP/1.0 404 Not Found" "text/plain; charset=utf-8"
NRESP=$((NRESP + 1))
expect_get /etc/zonas "HTTP/1.0 404 Not Found" "text/plain; charset=utf-8"
grep -q "$SECRET" "$TMP/g.b" && fail "(c) /etc/zonas fugó el secreto"
NRESP=$((NRESP + 1))
raw 'POST / HTTP/1.0\r\nContent-Length: 0\r\n\r\n' "$TMP/r"
[ "$(status_of "$TMP/r")" = "HTTP/1.0 501 Not Implemented" ] || fail "(c) POST: [$(status_of "$TMP/r")]"
[ "$(header_of "$TMP/r" Allow)" = "GET, HEAD" ] || fail "(c) 501 sin Allow"
NRESP=$((NRESP + 1))
raw 'HEAD / HTTP/1.0\r\n\r\n' "$TMP/r"
[ "$(status_of "$TMP/r")" = "HTTP/1.0 200 OK" ] || fail "(c) HEAD /: [$(status_of "$TMP/r")]"
[ "$(body_len "$TMP/r")" = 0 ] || fail "(c) HEAD / trae cuerpo"
NRESP=$((NRESP + 1))
waitcount "httpd 403 GET /sub" 1 50
waitcount "httpd 404 GET /noexiste" 1 50
echo "ok   (c) 8 rutas malas (.., %2e, '\\', //, consulta, '.x'): 400 sin contenido; /sub 403; /noexiste y /etc/zonas 404 sin el secreto; POST 501 con Allow; HEAD / sin cuerpo"

# (d) /estado otra vez: los marcos de los hijos volvieron todos.
sleep 1.5
expect_get /estado "HTTP/1.0 200 OK" "text/plain; charset=utf-8"
NRESP=$((NRESP + 1))
M1=$(field "$TMP/g.b" mem_libre_paginas)
P1=$(field "$TMP/g.b" peticiones)
[ "$M1" = "$M0" ] || fail "(d) /estado: memoria libre $M0 -> $M1 páginas tras $NRESP peticiones (fuga de marcos de los hijos)"
[ "$P1" = "$NRESP" ] || fail "(d) /estado: peticiones=$P1, el host vio $NRESP respuestas"
echo "ok   (d) /estado: mem_libre_paginas $M0 antes de (a) y $M1 ahora (ningún marco de los hijos ni COW quedó tomado); peticiones=$P1 = las del host"

# (e) Fin por inactividad: hijos recogidos, nada abierto, nada tomado.
NFORK=$((NRESP + 1))
waitcount "httpd fin peticiones=$NRESP" 1 900
HL=$(clean | grep '^httpd hijos ' | tail -1)
echo "$HL" | grep -qx "httpd hijos fork=$NFORK recogidos=$NFORK vivos=0 max=[1-4] mudos=1 muertos=0 en-linea=0 forkfail=0" || fail "(e) [$HL] (esperaba fork=$NFORK: $NRESP respuestas y la muda)"
has "httpd modo fork tope=4" || fail "(e) falta 'httpd modo fork tope=4'"
for _ in $(seq 50); do has "exec ok" && break; sleep 0.1; done
has "exec ok" || fail "(e) exec httpd no volvió al shell"
PS=$(ps_procs)
[ -z "$PS" ] || fail "(e) ps tras httpd: $(echo "$PS" | tr '\n' '|')"
socks_zero "(e) tras httpd"
C1=$(cowline)
[ "$(cowf "$C1" free)" = "$F0" ] && [ "$(cowf "$C1" shared)" = "$S0" ] || fail "(e) fork cow: antes [$C0], después [$C1]"
lock_clean "(e)"
tcp_used0 "(e)"
echo "ok   (e) [$HL], httpd fin peticiones=$NRESP; ps sin procesos; net socks en cero; fork cow free=$F0 shared=$S0 como antes; lock limpio; tcp used 0"

# (f) Zona hz en segundo plano con fork: el shell mira mientras httpd corre.
mf /m/hz "name=hz" "program=httpd" "mem=96" "procs=6" "ip=10.0.2.16" \
    "syscalls=1,4,5,7,12,13,14,15,17,18,19,20,21,22,28,29,31,33"
ok "zone create /m/hz" "zone created 1 hz defined"
ok "fs mkdir /zonas/hz/www" "fs mkdir ok"
ok "fs write /zonas/hz/www/hola.txt $ZHOLA" "fs write ok"
C2=$(cowline)
F2=$(cowf "$C2" free)
typewait "zone boot hz bg" 50
waitcount "httpd listen 80" 2 100
waitcount "httpd modo fork tope=4" 2 50
PORT=$ZPORT
slow /hola.txt "$TMP/slow" 4
sleep 1
slow_held "$TMP/slow" || fail "(f) el cliente lento no quedó retenido"
expect_get /hola.txt "HTTP/1.0 200 OK" "text/plain; charset=utf-8" 2
body_is "$ZHOLA"
expect_get / "HTTP/1.0 200 OK" "text/html; charset=utf-8" 2
grep -q "LapageriaOS: Seguro por diseño. Observable. Escrito por un copihue." "$TMP/g.b" || fail "(f) / sin el lema"
slow_held "$TMP/slow" || fail "(f) el lento ya no estaba retenido: sin concurrencia en la zona"
wait "$SPID" 2>/dev/null || true
[ "$(status_of "$TMP/slow")" = "HTTP/1.0 200 OK" ] && [ "$(body_of "$TMP/slow")" = "$ZHOLA" ] || fail "(f) lento: [$(status_of "$TMP/slow")] [$(body_of "$TMP/slow")]"
burst 6 /hola.txt
for i in 0 1 2 3 4 5; do burst_ok $i "$ZHOLA"; done
# El padre recoge de a ATICK (1 s) con hijos vivos.
sleep 2
PS=$(ps_procs)
[ "$(echo "$PS" | grep -c .)" = 1 ] || fail "(f) ps tras la ráfaga: $(echo "$PS" | tr '\n' '|')"
echo "$PS" | grep -q "zombi" && fail "(f) zombi tras la ráfaga: $PS"
echo "$PS" | grep -q " zona=1 " || fail "(f) ps: [$PS]"
socks
for f in used refs fds bad tcp.bad; do
    [ "$(sfield "$SL" "$f")" = 0 ] || fail "(f) net socks $f: $SL"
done
for f in tcp.held tcp.refs tcp.fds; do
    [ "$(sfield "$SL" "$f")" = 1 ] || fail "(f) net socks $f (solo el escuchador): $SL"
done
SLF=$SL
ok "zone halt hz" "zone halted hz pag=0"
[ -z "$(ps_procs)" ] || fail "(f) ps tras halt: $(ps_procs | tr '\n' '|')"
socks_zero "(f) tras halt"
C3=$(cowline)
[ "$(cowf "$C3" free)" = "$F2" ] || fail "(f) fork cow: antes de boot [$C2], tras halt [$C3]"
lock_clean "(f)"
echo "ok   (f) zona hz con fork (bg, 10.0.2.16): lento retenido y /hola.txt y / a la vez; ráfaga de 6: 200; después: ps [$PS], net socks solo el escuchador [$SLF]; halt pag=0, ps vacío, socks en cero, free=$F2 como antes, lock limpio"

# (g) Zona hq: la 29 y la 31, pero procs=1: fork da -43 y atiende en línea.
mf /m/hq "name=hq" "program=httpd" "mem=64" "procs=1" "ip=10.0.2.17" \
    "syscalls=1,4,5,7,12,13,14,15,17,18,19,20,21,22,28,29,31,33"
ok "zone create /m/hq" "zone created 2 hq defined"
ok "fs mkdir /zonas/hq/www" "fs mkdir ok"
ok "fs write /zonas/hq/www/hola.txt $QHOLA" "fs write ok"
typewait "zone boot hq bg" 50
waitcount "httpd modo fork tope=4" 3 100
PORT=$QPORT
expect_get /hola.txt "HTTP/1.0 200 OK" "text/plain; charset=utf-8"
body_is "$QHOLA"
expect_get /hola.txt "HTTP/1.0 200 OK" "text/plain; charset=utf-8"
body_is "$QHOLA"
waitcount "httpd fork -43 en linea" 2 50
ok "zone halt hq" "zone halted hq pag=0"
socks_zero "(g) tras halt"
lock_clean "(g)"
tcp_used0 "(g)"
echo "ok   (g) zona hq (procs=1): fork -43 (FORK_E_NPROC) dos veces, httpd atendió en línea: 200 con el cuerpo exacto; halt pag=0, net socks en cero, lock limpio, tcp used 0"
echo "ok   http03: accept()+fork() concurrente, cosecha sin zombis, sin fugas de sockets ni de marcos"
