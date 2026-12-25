#!/usr/bin/env bash
# HTTP-02: archivos estáticos de /www y observabilidad en vivo (/zonas, /fs) en
# httpd (src/user/httpd.lap; syscalls 33 www_read y 34 obs, zone.lap). Su
# propio QEMU, con hostfwd de un puerto del host al 80 del invitado.
#
# Antes de `exec httpd`, desde el shell: /www/index.html, /www/hola.txt,
# /www/sub/a.txt, /www/roto.txt (después `fs corrupt`), /www/zonas, /www/fs y
# /www/estado (archivos «sombra» que no deben tapar los endpoints), un secreto
# en /etc/zonas, el snapshot s1 y la zona w (zone create w 16). `fs stat` y
# `zone ls` dan los valores contra los que se comparan /fs y /zonas.
#
#   (a) GET / sirve /www/index.html: 200, text/html, el contenido exacto;
#       HEAD / la misma cabecera sin cuerpo
#   (b) GET /hola.txt y /sub/a.txt: 200, text/plain, contenido exacto
#   (c) /zonas: 200, zonas_vivas 2, la global y w (pag=0/16, proc, niega...)
#       como en `zone ls`; /fs: 200, bloques total/usados/libres y snaps
#       iguales a `fs stat`, `snap s1`; /estado sigue siendo /estado. Ninguno
#       es el archivo «sombra» de /www
#   (d) /noexiste y /etc/zonas (que existe fuera de /www): 404; /sub
#       (directorio): 403; /roto.txt (CRC malo): 500. Cuatro códigos distintos
#   (e) rutas malas, en crudo (sin que curl las normalice): /../etc/zonas,
#       /.., /www/../etc/zonas, //, /./hola.txt, /sub//a.txt, /sub/, '\',
#       %2e%2e, consulta y '#' en un archivo, byte de control, NUL, byte >=
#       0x80, ruta de 64 bytes y nombre de 16: todas 400, ninguna 200, ninguna
#       trae el secreto ni el contenido de /www
#   (f) httpd sale a los 60 s; `lock`: bug=0 viejos=0 desorden=0
#   (g) httpd en la zona w de `zone create` (sin la 33): /hola.txt 403 sin
#       contenido, / la página de siempre, /zonas y /fs 403; niega >= 4
#   (h) zona ww con manifiesto que pide la 33 (IP 10.0.2.16, bg): ve solo
#       /zonas/ww/www (su hola.txt; /index.html y /sub/a.txt 404), /zonas y /fs
#       403 (la 34 no se puede pedir), '..' 400; halt pag=0, lock limpio
#
# Uso: tests/qemu_http02_test.sh [imagen]. Necesita qemu-system-x86_64, socat, curl.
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
    tr -d '\r' < "$SERIAL" 2>/dev/null | tail -80 || true
    exit 1
}

start_qemu() {
    local try
    for try in 1 2 3 4 5 6; do
        HPORT=$((20000 + RANDOM % 20000))
        ZPORT=$((HPORT + 1))
        : > "$SERIAL"
        rm -f "$MON"
        qemu-system-x86_64 -cpu qemu64 -drive format=raw,file="$IMAGE" \
            -drive file="$DATA",format=raw,if=ide,index=1 \
            -display none -no-reboot \
            -nic none -netdev "user,id=n0,hostfwd=tcp:127.0.0.1:$HPORT-:80,hostfwd=tcp:127.0.0.1:$ZPORT-10.0.2.16:80" \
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
# ok <comando> <línea esperada>
ok() {
    typewait "$1" 80
    has "$2" || fail "'$1': falta la línea '$2'"
}
tcp_field() {
    tr -d '\r' < "$SERIAL" | grep '^tcp rx ' | tail -1 | tr ' ' '\n' | grep -A1 -x "$1" | tail -1
}
status_of() { head -1 "$1" | tr -d '\r'; }
header_of() { tr -d '\r' < "$1" | awk -v k="$2" 'NR > 1 && $0 == "" { exit } index($0, k ": ") == 1 { print substr($0, length(k) + 3) }'; }
# Petición cruda ($1, con printf) al servidor; la respuesta entera en $2.
raw() { printf "$1" | "$SOCAT" -t8 - TCP:127.0.0.1:"$HPORT" > "$2" 2>/dev/null; }
body_len() {
    local t h
    t=$(wc -c < "$1")
    h=$(LC_ALL=C awk 'BEGIN { h = -1 } { n += length($0) + 1; if (h < 0 && ($0 == "\r" || $0 == "")) h = n } END { print h }' "$1")
    [ "$h" -ge 0 ] || { echo -1; return; }
    echo $((t - h))
}
# get <ruta> <prefijo>: curl -0 (HTTP/1.0); cabeceras en $2.h, cuerpo en $2.b.
get() { "$CURL" -s -0 --path-as-is -D "$2.h" -o "$2.b" "http://127.0.0.1:$HPORT$1" || fail "curl $1"; }
# expect_get <ruta> <estado> <tipo>: y Content-Length = cuerpo.
expect_get() {
    get "$1" "$TMP/g"
    [ "$(status_of "$TMP/g.h")" = "$2" ] || fail "GET $1: esperaba [$2], llegó [$(status_of "$TMP/g.h")] ($(tr '\n' '|' < "$TMP/g.b" | head -c 300))"
    [ "$(header_of "$TMP/g.h" Content-Type)" = "$3" ] || fail "GET $1: Content-Type [$(header_of "$TMP/g.h" Content-Type)]"
    [ "$(header_of "$TMP/g.h" Content-Length)" = "$(wc -c < "$TMP/g.b" | tr -d ' ')" ] || fail "GET $1: Content-Length $(header_of "$TMP/g.h" Content-Length), cuerpo $(wc -c < "$TMP/g.b")"
}
# El cuerpo de la última respuesta es exactamente $1.
body_is() {
    printf '%s' "$1" > "$TMP/want"
    cmp -s "$TMP/want" "$TMP/g.b" || fail "cuerpo: esperaba [$1], llegó [$(tr '\n' '|' < "$TMP/g.b" | head -c 300)]"
}
# mf <archivo> <línea>...: manifiesto de zona, línea a línea.
mf() {
    local m=$1 l
    shift
    typewait "fs rm $m" 30
    for l in "$@"; do ok "fs append $m $l" "fs append ok"; done
}
field() { tr -d '\r' < "$1" | awk -v k="$2" '$1 == k { print $2 }'; }

SECRET=secretoetc
INDEX='<h1>hola desde www</h1>'
HOLA='hola mundo desde www'
ZHOLA='hola de la zona w'

start_qemu
for _ in $(seq 150); do grep -q "lapageria> " "$SERIAL" 2>/dev/null && break; sleep 0.2; done
grep -q "lapageria> " "$SERIAL" || fail "no shell prompt"

ok "fs format" "fs format ok"
ok "fs mkdir /www" "fs mkdir ok"
ok "fs write /www/index.html $INDEX" "fs write ok"
ok "fs write /www/hola.txt $HOLA" "fs write ok"
ok "fs mkdir /www/sub" "fs mkdir ok"
ok "fs write /www/sub/a.txt sub a" "fs write ok"
ok "fs write /www/roto.txt datosrotos" "fs write ok"
for s in zonas fs estado; do ok "fs write /www/$s sombra" "fs write ok"; done
ok "fs mkdir /etc" "fs mkdir ok"
ok "fs mkdir /m" "fs mkdir ok"
ok "fs write /etc/zonas $SECRET" "fs write ok"
ok "fs cat /www/index.html" "fs live $INDEX"
ok "fs snap s1" "fs snap ok"
ok "zone create w 16" "zone created 1"
ok "tcp plant" "tcp plant ok"
typewait "net up" 150
has "net up ok" || fail "net up"
# Lo que /fs y /zonas tienen que decir. fs stat va después de tcp plant (que
# escribe httpd) y de todo lo demás que escribe: /fs tiene que dar lo mismo.
typewait "fs stat" 80
st=$(tr -d '\r' < "$SERIAL" | grep '^fs stat total=' | tail -1)
T=$(echo "$st" | sed 's/.*total=\([0-9]*\).*/\1/'); U=$(echo "$st" | sed 's/.*usados=\([0-9]*\).*/\1/')
L=$(echo "$st" | sed 's/.*libres=\([0-9]*\).*/\1/'); S=$(echo "$st" | sed 's/.*snaps=\([0-9]*\).*/\1/')
[ -n "$T" ] && [ -n "$U" ] && [ -n "$L" ] && [ "$S" = 1 ] || fail "fs stat: [$st]"
ok "fs corrupt /www/roto.txt" "fs corrupt armed"
typewait "zone ls" 50
zw=$(tr -d '\r' < "$SERIAL" | grep '^zone 1 w root=' | tail -1)
echo "$zw" | grep -q " cap=16 proc=0/" || fail "zone ls: [$zw]"

typeline "exec httpd"
waitcount "httpd listen 80" 1 100
NRESP=0

# (a) GET / y HEAD / con /www/index.html.
expect_get / "HTTP/1.0 200 OK" "text/html; charset=utf-8"
body_is "$INDEX"
NRESP=$((NRESP + 1))
raw 'HEAD / HTTP/1.0\r\n\r\n' "$TMP/r"
[ "$(status_of "$TMP/r")" = "HTTP/1.0 200 OK" ] || fail "HEAD /: $(status_of "$TMP/r")"
[ "$(header_of "$TMP/r" Content-Length)" = "${#INDEX}" ] || fail "HEAD /: Content-Length $(header_of "$TMP/r" Content-Length)"
[ "$(body_len "$TMP/r")" = 0 ] || fail "HEAD /: trae cuerpo"
NRESP=$((NRESP + 1))
echo "ok   (a) GET / sirve /www/index.html: 200 text/html, ${#INDEX} bytes exactos; HEAD / sin cuerpo"

# (b) Archivos de texto.
expect_get /hola.txt "HTTP/1.0 200 OK" "text/plain; charset=utf-8"
body_is "$HOLA"
NRESP=$((NRESP + 1))
expect_get /sub/a.txt "HTTP/1.0 200 OK" "text/plain; charset=utf-8"
body_is "sub a"
NRESP=$((NRESP + 1))
waitcount "httpd 200 GET /hola.txt" 1 50
echo "ok   (b) GET /hola.txt y /sub/a.txt: 200 text/plain, contenido exacto"

# (c) /zonas, /fs y /estado: datos reales, no los archivos sombra.
expect_get /zonas "HTTP/1.0 200 OK" "text/plain; charset=utf-8"
NRESP=$((NRESP + 1))
cp "$TMP/g.b" "$TMP/zonas"
grep -q sombra "$TMP/zonas" && fail "/zonas sirvió /www/zonas"
[ "$(field "$TMP/zonas" zonas_vivas)" = 2 ] || fail "/zonas: $(tr '\n' '|' < "$TMP/zonas")"
grep -q '^zona 0 global estado=global pag=0/- ' "$TMP/zonas" || fail "/zonas sin la global: $(tr '\n' '|' < "$TMP/zonas")"
zl=$(grep '^zona 1 w ' "$TMP/zonas")
echo "$zl" | grep -q '^zona 1 w estado=sin-manifiesto pag=0/16 max=0 proc=0/[0-9]* niega=0 fuga=0 cpu=[0-9]*/20 ticks=0 tope=- ip=- bg=0$' || fail "/zonas, w: [$zl]"
zp=$(echo "$zw" | sed 's/.* proc=\([0-9]*\/[0-9]*\).*/\1/')
echo "$zl" | grep -q " proc=$zp " || fail "/zonas: proc de w distinto de zone ls ($zp): [$zl]"
expect_get /fs "HTTP/1.0 200 OK" "text/plain; charset=utf-8"
NRESP=$((NRESP + 1))
cp "$TMP/g.b" "$TMP/fs"
grep -q sombra "$TMP/fs" && fail "/fs sirvió /www/fs"
[ "$(field "$TMP/fs" bloques_total)" = "$T" ] || fail "/fs: total $(field "$TMP/fs" bloques_total), fs stat $T"
[ "$(field "$TMP/fs" bloques_usados)" = "$U" ] || fail "/fs: usados $(field "$TMP/fs" bloques_usados), fs stat $U"
[ "$(field "$TMP/fs" bloques_libres)" = "$L" ] || fail "/fs: libres $(field "$TMP/fs" bloques_libres), fs stat $L"
[ "$(field "$TMP/fs" snaps)" = 1 ] || fail "/fs: snaps $(field "$TMP/fs" snaps)"
[ $((U + L)) = "$T" ] || fail "/fs: usados + libres != total"
grep -q '^snap s1 gen=[0-9]* raiz=[0-9]*$' "$TMP/fs" || fail "/fs sin snap s1: $(tr '\n' '|' < "$TMP/fs")"
expect_get /estado "HTTP/1.0 200 OK" "text/plain; charset=utf-8"
NRESP=$((NRESP + 1))
grep -q sombra "$TMP/g.b" && fail "/estado sirvió /www/estado"
[ -n "$(field "$TMP/g.b" ticks)" ] || fail "/estado sin ticks"
expect_get "/zonas?x=1" "HTTP/1.0 200 OK" "text/plain; charset=utf-8"
NRESP=$((NRESP + 1))
echo "ok   (c) /zonas: 2 vivas, global y [$zl]; /fs: total=$T usados=$U libres=$L snaps=1 (= fs stat) y snap s1; /estado con ticks; ningún archivo sombra"

# (d) 404, 403, 500: códigos distintos para hechos distintos.
expect_get /noexiste "HTTP/1.0 404 Not Found" "text/plain; charset=utf-8"
NRESP=$((NRESP + 1))
expect_get /etc/zonas "HTTP/1.0 404 Not Found" "text/plain; charset=utf-8"
grep -q "$SECRET" "$TMP/g.b" && fail "/etc/zonas fugó el secreto"
NRESP=$((NRESP + 1))
expect_get /sub/noexiste.txt "HTTP/1.0 404 Not Found" "text/plain; charset=utf-8"
NRESP=$((NRESP + 1))
expect_get /hola.txt/x "HTTP/1.0 404 Not Found" "text/plain; charset=utf-8"
NRESP=$((NRESP + 1))
expect_get /sub "HTTP/1.0 403 Forbidden" "text/plain; charset=utf-8"
grep -q "directorio sin listado" "$TMP/g.b" || fail "/sub: $(cat "$TMP/g.b")"
NRESP=$((NRESP + 1))
expect_get /roto.txt "HTTP/1.0 500 Internal Server Error" "text/plain; charset=utf-8"
grep -q "error de disco" "$TMP/g.b" || fail "/roto.txt: $(cat "$TMP/g.b")"
grep -q atosrotos "$TMP/g.b" && fail "/roto.txt: trae el contenido del archivo"
NRESP=$((NRESP + 1))
waitcount "httpd 404 GET /noexiste" 1 50
waitcount "httpd 403 GET /sub" 1 50
waitcount "httpd 500 GET /roto.txt" 1 50
echo "ok   (d) /noexiste, /etc/zonas (fuera de /www), /sub/noexiste.txt, /hola.txt/x: 404; /sub: 403 (directorio); /roto.txt: 500 (CRC)"

# (e) Rutas malas en crudo: siempre 400, nunca contenido.
LONG=$(printf 'a%.0s' $(seq 64))
SEG16=abcdefghijklmnop
bad=0
for p in '/../etc/zonas' '/..' '/www/../etc/zonas' '//' '/.' '/./hola.txt' '/sub//a.txt' '/sub/' \
         '/sub/../hola.txt' '/..%%2fetc%%2fzonas' '/%%2e%%2e/etc/zonas' '/a\\b' '/hola.txt?x=1' '/hola.txt#f' \
         '/.hola' "/$LONG" "/$SEG16" '/hola\001.txt' '/hola\000.txt' '/hol\303\241.txt' '/hola\177.txt' \
         '/...' '/sub/..' '/~root' '/hola.txt;x' '/a:b'; do
    raw "GET $p HTTP/1.0\r\n\r\n" "$TMP/r"
    st=$(status_of "$TMP/r")
    [ "$st" = "HTTP/1.0 400 Bad Request" ] || fail "GET $p: esperaba 400, llegó [$st]"
    grep -q "$SECRET" "$TMP/r" && fail "GET $p fugó /etc/zonas"
    grep -q "hola mundo\|<h1>" "$TMP/r" && fail "GET $p sirvió un archivo de /www"
    NRESP=$((NRESP + 1))
    bad=$((bad + 1))
done
echo "ok   (e) $bad rutas malas (.., ., //, '\\', %2e, consulta, '#', control, NUL, 0x7f, >= 0x80, 64 bytes, nombre de 16...): todas 400, sin fuga"

# (f) Sale a los 60 s sin conexiones; los candados quedan limpios.
waitcount "httpd fin peticiones=$NRESP" 1 800
for _ in $(seq 50); do has "exec ok" && break; sleep 0.1; done
has "exec ok" || fail "exec httpd no volvió al shell"
typewait "lock" 30
lk=$(tr -d '\r' < "$SERIAL" | grep '^lock fs=' | tail -1)
echo "$lk" | grep -q '^lock fs=libre zone=libre net=libre ' || fail "lock: [$lk]"
echo "$lk" | grep -q ' viejos=0 bug=0 desorden=0 ' || fail "lock: [$lk]"
echo "ok   (f) httpd fin peticiones=$NRESP, exec ok; lock: candados libres, viejos=0 bug=0 desorden=0"

# (g) En la zona w de `zone create` (sin la 33): ni /www global ni propia, y
# sin observabilidad. Las negaciones son -1 (fuera de la máscara) y suman niega.
ok "fs mkdir /zonas/w/www" "fs mkdir ok"
ok "fs write /zonas/w/www/hola.txt $ZHOLA" "fs write ok"
typewait "zone net w" 30
has "zone net ok" || fail "zone net"
typeline "zone exec w httpd"
waitcount "httpd listen 80" 2 100
expect_get /hola.txt "HTTP/1.0 403 Forbidden" "text/plain; charset=utf-8"
grep -q "la zona no tiene la syscall 33" "$TMP/g.b" || fail "zona w /hola.txt: $(cat "$TMP/g.b")"
grep -q "hola" "$TMP/g.b" && fail "zona w: /hola.txt trae contenido"
expect_get / "HTTP/1.0 200 OK" "text/html; charset=utf-8"
grep -q "LapageriaOS: Seguro por diseño. Observable. Escrito por un copihue." "$TMP/g.b" || fail "zona w: GET / sin el lema"
grep -q "hola desde www" "$TMP/g.b" && fail "zona w: GET / sirvió el index.html global"
expect_get /zonas "HTTP/1.0 403 Forbidden" "text/plain; charset=utf-8"
grep -q "solo la zona global" "$TMP/g.b" || fail "zona w /zonas: $(cat "$TMP/g.b")"
expect_get /fs "HTTP/1.0 403 Forbidden" "text/plain; charset=utf-8"
grep -q "bloques_" "$TMP/g.b" && fail "zona w: /fs trae datos"
waitcount "httpd fin peticiones=4" 1 800
for _ in $(seq 50); do has "zone exec ok" && break; sleep 0.1; done
has "zone exec ok" || fail "zone exec w no terminó"
typewait "zone ls" 50
zl2=$(tr -d '\r' < "$SERIAL" | grep '^zone 1 w root=' | tail -1)
ng=$(echo "$zl2" | sed 's/.* niega=\([0-9]*\).*/\1/')
# /hola.txt, / (index.html), /zonas y /fs: cuatro syscalls fuera de la máscara.
[ "${ng:-0}" -ge 4 ] || fail "zone ls: niega de w < 4 ($zl2)"
echo "$zl2" | grep -q "pag=0" || fail "zone ls: w con páginas tomadas ($zl2)"
echo "ok   (g) zona w (sin la 33): /hola.txt 403 sin contenido, / con el lema, /zonas y /fs 403; niega=$ng, pag=0"

# (h) Zona con manifiesto que pide la 33, con IP propia (10.0.2.16) y en
# segundo plano: lee solo /zonas/ww/www. /zonas sigue siendo 403 (la 34 no se
# puede pedir en un manifiesto).
mf /m/ww "name=ww" "program=httpd" "mem=32" "ip=10.0.2.16" "syscalls=1,5,7,12,13,14,15,17,18,19,20,21,22,28,33"
ok "zone create /m/ww" "zone created 2 ww defined"
ok "fs mkdir /zonas/ww/www" "fs mkdir ok"
ok "fs write /zonas/ww/www/hola.txt $ZHOLA" "fs write ok"
ok "zone boot ww bg" "zone boot bg ww pid=1"
waitcount "httpd listen 80" 3 100
ZH=$HPORT
HPORT=$ZPORT
expect_get /hola.txt "HTTP/1.0 200 OK" "text/plain; charset=utf-8"
body_is "$ZHOLA"
expect_get /index.html "HTTP/1.0 404 Not Found" "text/plain; charset=utf-8"
expect_get /sub/a.txt "HTTP/1.0 404 Not Found" "text/plain; charset=utf-8"
expect_get / "HTTP/1.0 200 OK" "text/html; charset=utf-8"
grep -q "LapageriaOS: Seguro por diseño. Observable. Escrito por un copihue." "$TMP/g.b" || fail "zona ww: GET / sin el lema"
grep -q "hola desde www" "$TMP/g.b" && fail "zona ww: GET / sirvió el index.html global"
expect_get /zonas "HTTP/1.0 403 Forbidden" "text/plain; charset=utf-8"
expect_get /fs "HTTP/1.0 403 Forbidden" "text/plain; charset=utf-8"
for p in '/../../www/hola.txt' '/../hola.txt' '//hola.txt'; do
    raw "GET $p HTTP/1.0\r\n\r\n" "$TMP/r"
    [ "$(status_of "$TMP/r")" = "HTTP/1.0 400 Bad Request" ] || fail "zona ww: $p: $(status_of "$TMP/r")"
done
HPORT=$ZH
ok "zone halt ww" "zone halted ww pag=0"
typewait "zone ls" 50
zl3=$(tr -d '\r' < "$SERIAL" | grep '^zone 2 ww root=' | tail -1)
ng3=$(echo "$zl3" | sed 's/.* niega=\([0-9]*\).*/\1/')
[ "${ng3:-0}" -ge 2 ] || fail "zone ls: niega de ww < 2 tras /zonas y /fs ($zl3)"
typewait "lock" 30
lk=$(tr -d '\r' < "$SERIAL" | grep '^lock fs=' | tail -1)
echo "$lk" | grep -q '^lock fs=libre zone=libre net=libre ' || fail "lock tras las zonas: [$lk]"
echo "$lk" | grep -q ' viejos=0 bug=0 desorden=0 ' || fail "lock tras las zonas: [$lk]"
for _ in $(seq 60); do
    typewait "tcp stat" 30
    [ "$(tcp_field used)" = 0 ] && break
    sleep 0.5
done
[ "$(tcp_field used)" = 0 ] || fail "tcp stat: used=$(tcp_field used) al final"
echo "ok   (h) zona ww (manifiesto con la 33, 10.0.2.16, bg): /hola.txt de /zonas/ww/www, /index.html y /sub/a.txt (globales) 404, / con el lema, /zonas y /fs 403, '..' y '//' 400; niega=$ng3, halted pag=0, lock limpio, tcp used 0"
