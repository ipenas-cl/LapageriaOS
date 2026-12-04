#!/usr/bin/env bash
# WEB: servidor HTTP/1.0 de anillo 3 (src/user/httpd.lap), en su propio QEMU.
#
# hostfwd lleva un puerto del host al 80 del invitado. Todo lo maneja el host:
# mientras httpd corre, `exec` no devuelve el shell.
#
#   (a) GET / con curl: 200, text/html, Content-Length igual al cuerpo,
#       lema «LapageriaOS: Seguro por diseño. Observable. Escrito por un copihue.»
#   (b) HEAD /: la misma cabecera, sin cuerpo; 404, 501 (POST, con Allow),
#       400 (línea mala, versión mala, petición más larga que el búfer),
#       consulta ignorada en la ruta, conexión muda (cierra a los 5 s sin
#       contestar y sigue atendiendo)
#   (c) /estado: ticks en vivo (dos lecturas con 2 s de diferencia en el host
#       avanzan entre 100 y 600 ticks), segundos = ticks / 100, kib = 4 *
#       páginas, la memoria libre es la misma en las dos lecturas y cuadra con
#       la del arranque menos las páginas de httpd y las que tomó `net up`
#   (d) 20 peticiones seguidas; al pasar 60 s sin conexiones httpd sale solo,
#       `httpd fin peticiones=N` con N = las respuestas que vio el host, el
#       shell vuelve y no quedan sockets (tcp stat used 0)
#   (e) en una zona con red: / funciona, /estado da 503 (la syscall 7 con
#       `@estado` devuelve -13, la negación de ruta, en una zona; ZONAS-01) y la zona cuenta la negación
#
# Uso: tests/qemu_http_test.sh [imagen]. Necesita qemu-system-x86_64, socat, curl.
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
    tr -d '\r' < "$SERIAL" 2>/dev/null || true
    exit 1
}

start_qemu() {
    local try
    for try in 1 2 3 4 5 6; do
        HPORT=$((20000 + RANDOM % 20000))
        : > "$SERIAL"
        rm -f "$MON"
        qemu-system-x86_64 -cpu qemu64 -drive format=raw,file="$IMAGE" \
            -drive file="$DATA",format=raw,if=ide,index=1 \
            -display none -no-reboot \
            -nic none -netdev "user,id=n0,hostfwd=tcp:127.0.0.1:$HPORT-:80" \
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

mon() { echo "$1" | socat - UNIX-CONNECT:"$MON" >/dev/null; }
typeline() {
    local s=$1 i c k
    for ((i = 0; i < ${#s}; i++)); do
        c=${s:i:1}
        case "$c" in " ") k=spc ;; "-") k=minus ;; *) k=$c ;; esac
        mon "sendkey $k"
    done
    mon "sendkey ret"
    sleep 0.3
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
waitcount() {
    local want=$1 n=$2 i
    for i in $(seq "$3"); do
        if [ "$(count "$want")" -ge "$n" ]; then return 0; fi
        sleep 0.1
    done
    fail "line '$want' x$n"
}
tcp_field() {
    tr -d '\r' < "$SERIAL" | grep '^tcp rx ' | tail -1 | tr ' ' '\n' | grep -A1 -x "$1" | tail -1
}
# Petición cruda ($1, con printf) al servidor; la respuesta entera en $2.
raw() { printf "$1" | "$SOCAT" -t8 - TCP:127.0.0.1:"$HPORT" > "$2" 2>/dev/null; }
# Línea de estado y cabeceras de una respuesta guardada.
status_of() { head -1 "$1" | tr -d '\r'; }
header_of() { tr -d '\r' < "$1" | awk -v k="$2" 'NR > 1 && $0 == "" { exit } index($0, k ": ") == 1 { print substr($0, length(k) + 3) }'; }
# Bytes después de la línea en blanco.
body_len() {
    local t h
    t=$(wc -c < "$1")
    h=$(LC_ALL=C awk 'BEGIN { h = -1 } { n += length($0) + 1; if (h < 0 && ($0 == "\r" || $0 == "")) h = n } END { print h }' "$1")
    [ "$h" -ge 0 ] || { echo -1; return; }
    echo $((t - h))
}
# Campo de /estado guardado en $1.
est_field() { tr -d '\r' < "$1" | awk -v k="$2" '$1 == k { print $2 }'; }
# Cuenta las respuestas que vio el host.
NRESP=0
expect() {
    # expect archivo "HTTP/1.0 código texto"
    [ "$(status_of "$1")" = "$2" ] || fail "esperaba [$2], llegó [$(status_of "$1")] ($(head -c 200 "$1" | tr -d '\r' | tr '\n' '|'))"
    NRESP=$((NRESP + 1))
}

start_qemu
for _ in $(seq 150); do grep -q "lapageria> " "$SERIAL" 2>/dev/null && break; sleep 0.2; done
grep -q "lapageria> " "$SERIAL" || fail "no shell prompt"
boot_free=$(tr -d '\r' < "$SERIAL" | grep '^pmm free=' | head -1 | sed 's/^pmm free=//; s/ .*//')
[ -n "$boot_free" ] || fail "no hay 'pmm free=' en el arranque"

typewait "fs format" 50
typewait "tcp plant" 80
has "tcp plant ok" || fail "tcp plant"
typewait "net up" 150
has "net up ok" || fail "net up"

# 1. exec httpd: escucha en el 80.
typeline "exec httpd"
waitcount "httpd listen 80" 1 100
H=127.0.0.1:$HPORT

# (a) GET / con curl, HTTP/1.0.
"$CURL" -s -0 -D "$TMP/h1" -o "$TMP/b1" "http://$H/" || fail "curl GET /"
expect "$TMP/h1" "HTTP/1.0 200 OK"
[ "$(header_of "$TMP/h1" Content-Type)" = "text/html; charset=utf-8" ] || fail "GET /: Content-Type [$(header_of "$TMP/h1" Content-Type)]"
cl=$(header_of "$TMP/h1" Content-Length)
[ "$cl" = "$(wc -c < "$TMP/b1" | tr -d ' ')" ] || fail "GET /: Content-Length $cl, cuerpo de $(wc -c < "$TMP/b1") bytes"
grep -q "<h1>LapageriaOS</h1>" "$TMP/b1" || fail "GET /: cuerpo sin <h1>"
grep -q "LapageriaOS: Seguro por diseño. Observable. Escrito por un copihue." "$TMP/b1" || fail "GET /: cuerpo sin el lema"
waitcount "httpd 200 GET /" 1 50
echo "ok   (a) GET / con curl: 200, text/html, Content-Length $cl igual al cuerpo, lema presente"

# (b) HEAD, errores y bordes, con peticiones crudas.
raw 'HEAD / HTTP/1.0\r\n\r\n' "$TMP/r"
expect "$TMP/r" "HTTP/1.0 200 OK"
[ "$(header_of "$TMP/r" Content-Length)" = "$cl" ] || fail "HEAD /: Content-Length distinto de GET"
[ "$(body_len "$TMP/r")" = 0 ] || fail "HEAD /: trae $(body_len "$TMP/r") bytes de cuerpo"
raw 'GET /nada HTTP/1.0\r\n\r\n' "$TMP/r"
expect "$TMP/r" "HTTP/1.0 404 Not Found"
raw 'POST / HTTP/1.0\r\nContent-Length: 0\r\n\r\n' "$TMP/r"
expect "$TMP/r" "HTTP/1.0 501 Not Implemented"
[ "$(header_of "$TMP/r" Allow)" = "GET, HEAD" ] || fail "501 sin Allow"
raw 'HOLA\r\n\r\n' "$TMP/r"
expect "$TMP/r" "HTTP/1.0 400 Bad Request"
raw 'GET / HTTP/2.0\r\n\r\n' "$TMP/r"
expect "$TMP/r" "HTTP/1.0 400 Bad Request"
raw 'GET sinbarra HTTP/1.0\r\n\r\n' "$TMP/r"
expect "$TMP/r" "HTTP/1.0 400 Bad Request"
raw 'GET /?a=1 HTTP/1.1\nHost: x\n\n' "$TMP/r"
expect "$TMP/r" "HTTP/1.0 200 OK"
# 3000 bytes sin línea en blanco: no cabe en el búfer (2048).
{ printf 'GET /'; head -c 3000 /dev/zero | tr '\0' 'a'; } | "$SOCAT" -t8 - TCP:"$H" > "$TMP/r" 2>/dev/null
expect "$TMP/r" "HTTP/1.0 400 Bad Request"
waitcount "httpd 404 GET /nada" 1 50
waitcount "httpd 501 POST /" 1 50
has "httpd 200 HEAD /" || fail "falta la línea 'httpd 200 HEAD /'"
[ "$(count 'httpd 400 -')" -ge 4 ] || fail "esperaba 4 líneas 'httpd 400 -'"
# Conexión muda: httpd espera 5 s, cierra sin contestar y sigue.
t0=$(date +%s)
"$SOCAT" -t10 -T10 /dev/null TCP:"$H",shut-none > "$TMP/r" 2>/dev/null &
SPID=$!
sleep 0.5
"$CURL" -s -0 -o "$TMP/b2" --max-time 15 "http://$H/" || fail "curl tras la conexión muda"
wait "$SPID" 2>/dev/null || true
t1=$(date +%s)
[ ! -s "$TMP/r" ] || fail "la conexión muda recibió respuesta"
cmp -s "$TMP/b1" "$TMP/b2" || fail "GET / tras la conexión muda: cuerpo distinto"
NRESP=$((NRESP + 1))
[ $((t1 - t0)) -ge 4 ] || fail "la conexión muda no esperó el plazo ($((t1 - t0)) s)"
echo "ok   (b) HEAD sin cuerpo; 404; 501 con Allow; 400 (línea, versión, ruta sin /, 3000 bytes); consulta ignorada; conexión muda cerrada a los $((t1 - t0)) s y el siguiente GET atendido"

# (c) /estado, dos lecturas con 2 s de diferencia.
"$CURL" -s -0 -D "$TMP/he1" -o "$TMP/e1" "http://$H/estado" || fail "curl /estado 1"
expect "$TMP/he1" "HTTP/1.0 200 OK"
sleep 2
"$CURL" -s -0 -D "$TMP/he2" -o "$TMP/e2" "http://$H/estado" || fail "curl /estado 2"
expect "$TMP/he2" "HTTP/1.0 200 OK"
[ "$(header_of "$TMP/he1" Content-Type)" = "text/plain; charset=utf-8" ] || fail "/estado: Content-Type"
[ "$(header_of "$TMP/he1" Content-Length)" = "$(wc -c < "$TMP/e1" | tr -d ' ')" ] || fail "/estado: Content-Length"
t1=$(est_field "$TMP/e1" ticks); t2=$(est_field "$TMP/e2" ticks)
f1=$(est_field "$TMP/e1" mem_libre_paginas); f2=$(est_field "$TMP/e2" mem_libre_paginas)
k1=$(est_field "$TMP/e1" mem_libre_kib); s1=$(est_field "$TMP/e1" segundos)
c1=$(est_field "$TMP/e1" zona_ticks_cobrados); c2=$(est_field "$TMP/e2" zona_ticks_cobrados)
p1=$(est_field "$TMP/e1" peticiones); p2=$(est_field "$TMP/e2" peticiones)
[ -n "$t1" ] && [ -n "$t2" ] && [ -n "$f1" ] && [ -n "$c1" ] || fail "/estado sin campos: $(tr '\n' '|' < "$TMP/e1")"
[ "$(est_field "$TMP/e1" hz)" = 100 ] || fail "/estado: hz"
dt=$((t2 - t1))
[ "$dt" -ge 100 ] && [ "$dt" -le 600 ] || fail "/estado: los ticks avanzaron $dt en 2 s"
[ "$s1" = $((t1 / 100)) ] || fail "/estado: segundos $s1 con ticks $t1"
[ "$k1" = $((f1 * 4)) ] || fail "/estado: kib $k1 con páginas $f1"
[ "$f1" = "$f2" ] || fail "/estado: la memoria libre cambió sin que nadie pidiera páginas ($f1 -> $f2)"
[ "$c2" -ge "$c1" ] && [ "$c2" -le "$t2" ] || fail "/estado: zona_ticks_cobrados $c1 -> $c2 (ticks $t2)"
[ "$p2" = $((p1 + 1)) ] || fail "/estado: peticiones $p1 -> $p2"
[ "$p1" = $((NRESP - 1)) ] || fail "/estado: peticiones=$p1, el host vio $((NRESP - 1)) respuestas antes y esta"
echo "ok   (c) /estado: ticks $t1 -> $t2 ($dt en 2 s del host), segundos = ticks/100, kib = 4*páginas, memoria libre $f1 páginas en las dos lecturas, zona_ticks_cobrados $c1 -> $c2, peticiones $p1 -> $p2"

# (d) 20 peticiones seguidas y el cierre por inactividad.
for i in $(seq 20); do
    "$CURL" -s -0 -o /dev/null -w '%{http_code}\n' "http://$H/estado?i=$i" > "$TMP/code" || fail "curl $i"
    [ "$(cat "$TMP/code")" = 200 ] || fail "petición $i: $(cat "$TMP/code")"
    NRESP=$((NRESP + 1))
done
echo "ok   (d) 20 peticiones seguidas a /estado: 200"
# Sale tras 60 s sin conexiones (accept con plazo 6000).
waitcount "httpd fin peticiones=$NRESP" 1 800
for _ in $(seq 50); do grep -q "^exec ok" <(tr -d '\r' < "$SERIAL") && break; sleep 0.1; done
has "exec ok" || fail "exec httpd no volvió al shell"
freed=$(tr -d '\r' < "$SERIAL" | grep '^exit pid=' | tail -1 | sed 's/.*freed=//')
[ -n "$freed" ] || fail "no hay 'exit pid=... freed='"
for _ in $(seq 60); do
    typewait "tcp stat" 30
    [ "$(tcp_field used)" = 0 ] && break
    sleep 0.5
done
[ "$(tcp_field used)" = 0 ] && [ "$(tcp_field lst)" = 0 ] || fail "tcp stat: used=$(tcp_field used) lst=$(tcp_field lst) tras salir httpd"
[ "$(tcp_field bad)" = 0 ] || fail "tcp stat: bad=$(tcp_field bad)"
echo "ok   (d) 60 s sin conexiones: httpd fin peticiones=$NRESP (las que vio el host), exec ok, freed=$freed, tcp stat used 0 lst 0"
# La memoria libre de /estado: la del arranque menos las páginas de httpd y las
# que tomaron fs format, tcp plant y net up (el resto).
rest=$((boot_free - f1 - freed))
[ "$rest" -ge 0 ] || fail "/estado: memoria libre $f1 > arranque $boot_free - httpd $freed"

# (e) En una zona con red: / sí, /estado no.
typewait "zone create w 16" 50
typewait "zone net w" 30
has "zone net ok" || fail "zone net"
typeline "zone exec w httpd"
waitcount "httpd listen 80" 2 100
"$CURL" -s -0 -D "$TMP/hz" -o "$TMP/bz" "http://$H/" || fail "curl GET / en zona"
expect "$TMP/hz" "HTTP/1.0 200 OK"
"$CURL" -s -0 -D "$TMP/hz" -o "$TMP/bz" "http://$H/estado" || fail "curl /estado en zona"
expect "$TMP/hz" "HTTP/1.0 503 Service Unavailable"
grep -q "syscall 7 = -13" "$TMP/bz" || fail "/estado en zona: $(cat "$TMP/bz")"
waitcount "httpd fin peticiones=2" 1 800
for _ in $(seq 50); do has "zone exec ok" && break; sleep 0.1; done
has "zone exec ok" || fail "zone exec w no terminó"
typewait "zone ls" 50
zl=$(tr -d '\r' < "$SERIAL" | grep '^zone [0-9]* w root=' | tail -1)
echo "$zl" | grep -q "niega=[1-9]" || fail "zone ls: w sin niega ($zl)"
echo "$zl" | grep -q "pag=0" || fail "zone ls: w con páginas tomadas ($zl)"
echo "ok   (e) zona con red: GET / 200, /estado 503 (syscall 7 @estado = -13), niega>0, pag=0"
for _ in $(seq 60); do
    typewait "tcp stat" 30
    [ "$(tcp_field used)" = 0 ] && break
    sleep 0.5
done
[ "$(tcp_field used)" = 0 ] || fail "tcp stat: used=$(tcp_field used) al final"
typewait "echo vivo" 20
has "vivo" || fail "el shell no respondió"
echo "ok   /estado memoria: arranque $boot_free = libre $f1 + httpd $freed + $rest (fs, tcp plant, net up); shell vivo, used 0"
