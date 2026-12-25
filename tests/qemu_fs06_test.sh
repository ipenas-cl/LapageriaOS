#!/usr/bin/env bash
# FS-06: `fs send -i <base> <snap> <ruta>` y `fs recv` incremental (flujo LFS5
# con flags 2, cabecera de 60 bytes con el nombre y la huella de la base, y
# CRC32 de punta a punta; docs/fs.md «Send y recv incremental (FS-06)»).
#
# A. s1 -> s2 con las cuatro clases de cambio: `+` (un archivo y un directorio
#    con contenido), `M` (un archivo chico), `-` (un archivo y un directorio con
#    contenido) y `T` (archivo -> directorio y directorio -> archivo), con un
#    archivo de 20 KiB y un directorio sin tocar. `fs send -i s1 s2` da 17
#    registros y 298 bytes (60 + 234 + 4, contados a mano), estrictamente menos
#    que `fs send s2` entero; la huella de la cabecera es `fs huella s1`. `fs
#    recv` lo arma como s3 con 20 bloques nuevos (el scrub sube exactamente 20,
#    menos que los 42 del archivo de 20 KiB solo: lo que no cambió se comparte
#    con s1, COW), en un commit; `fs diff s2 s3` y `fs diff s3 s2` dan 0, `fs
#    diff s1 s3` da los mismos cambios que `fs diff s1 s2`, y la huella de s3 es
#    la de s2. El flujo entero sigue igual que en FS-05.
# B. Corrupción del flujo incremental, cada caso sin commit, sin snapshot nuevo
#    y con el mismo scrub: 1 byte de la cabecera (76), del payload o del CRC
#    final (64), flags (64); truncado por 1 byte, por debajo de la cabecera y
#    vacío (62); con los CRC rehechos (`fs reseal`): raíz que no es 'D', cuenta
#    de registros, tipo de un '=' que no calza con la base (75), huella (74),
#    nombre de base de otro snapshot (74) o de uno que no existe (73). Una falla
#    inyectada a mitad de la reconstrucción (72) no deja huérfanos.
# C. Base de verdad: borrada (73) y otra con el mismo nombre y otro contenido
#    (74), sin snapshot nuevo y con el scrub limpio; s3 sigue entero aunque su
#    base ya no esté (los bloques compartidos siguen vivos). Los códigos de
#    `fs send -i` (50, 51, 52, 73, 77) y `fs recv` (57).
# D. Dos arranques: con el mismo data.img, s3 sigue (misma raíz y generación),
#    `fs diff s2 s3` en 0, su huella y el scrub iguales.
#
# Sin `sleep` como sincronización: cada comando espera su prompt en COM1.
# Uso: tests/qemu_fs06_test.sh [imagen]
# Necesita: qemu-system-x86_64, socat.
set -u
IMAGE=${1:-build/lapageriaos.img}
SOCAT=$(command -v socat) || { echo "FAIL: falta socat"; exit 1; }
[ -f "$IMAGE" ] || { echo "FAIL: no hay imagen $IMAGE"; exit 1; }
TMP=$(mktemp -d); MON=$TMP/mon.sock; SERIAL=$TMP/serial0.log
DATA=$TMP/data.img
BOOT=$TMP/boot.img
QPID=""
BOOTS=0
OUT=""
cp "$IMAGE" "$BOOT"
dd if=/dev/zero of="$DATA" bs=512 count=2048 status=none

stop_qemu() {
    if [ -n "${QPID:-}" ] && kill -0 "$QPID" 2>/dev/null; then
        echo quit | "$SOCAT" - UNIX-CONNECT:"$MON" >/dev/null 2>&1 || true
        local i
        for i in $(seq 100); do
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
    echo "--- serial (últimas 70 líneas) ---"
    tr -d '\r' < "$SERIAL" 2>/dev/null | tail -70 || true
    exit 1
}

prompts() { grep -c "lapageria> " "$SERIAL" 2>/dev/null || true; }

start_qemu() {
    stop_qemu
    BOOTS=$((BOOTS + 1))
    SERIAL=$TMP/serial$BOOTS.log
    : > "$SERIAL"
    rm -f "$MON"
    # shellcheck disable=SC2086
    qemu-system-x86_64 -cpu qemu64 ${QEMU_EXTRA:-} -drive format=raw,file="$BOOT" \
        -drive file="$DATA",format=raw,if=ide,index=1 \
        -display none -no-reboot \
        -serial file:"$SERIAL" -monitor unix:"$MON",server,nowait &
    QPID=$!
    local i
    for i in $(seq 100); do
        [ -S "$MON" ] && break
        kill -0 "$QPID" 2>/dev/null || fail "qemu terminó al arrancar"
        sleep 0.05
    done
    for i in $(seq 1200); do
        [ "$(prompts)" -ge 1 ] && return 0
        kill -0 "$QPID" 2>/dev/null || fail "qemu terminó antes del prompt"
        sleep 0.05
    done
    fail "no apareció el prompt del shell"
}

keys() {
    local s=$1 i c k seq=""
    for ((i = 0; i < ${#s}; i++)); do
        c=${s:i:1}
        case "$c" in
            " ") k=spc ;; "-") k=minus ;; "/") k=slash ;; ".") k=dot ;;
            "=") k=equal ;; *) k=$c ;;
        esac
        seq="${seq}sendkey $k"$'\n'
    done
    seq="${seq}sendkey ret"$'\n'
    # Como tests/qemu_mon.sh: un connect() rechazado (QEMU no leyó nada) se
    # reintenta; cualquier otro error falla la prueba. Ninguna tecla se
    # pierde en silencio.
    local err
    for i in $(seq 100); do
        if err=$(printf '%s' "$seq" | "$SOCAT" -t 0.3 - UNIX-CONNECT:"$MON" 2>&1 >/dev/null); then
            return 0
        fi
        case "$err" in
            *"connect("*) sleep 0.05 ;;
            *) break ;;
        esac
    done
    fail "monitor de QEMU: no se entregó '$s': $err"
}

run() {
    local cmd=$1 cap=${2:-120} before off i
    before=$(prompts)
    off=$(wc -c < "$SERIAL" | tr -d ' ')
    keys "$cmd"
    for ((i = 0; i < cap * 20; i++)); do
        if [ "$(prompts)" -gt "$before" ]; then
            OUT=$(tail -c +$((off + 1)) "$SERIAL" | tr -d '\r')
            return 0
        fi
        kill -0 "$QPID" 2>/dev/null || fail "qemu terminó durante: $cmd"
        sleep 0.05
    done
    OUT=$(tail -c +$((off + 1)) "$SERIAL" | tr -d '\r')
    fail "sin prompt (tope ${cap}s) tras: $cmd"
}

flat() { printf '%s' "$OUT" | tr '\n' '|'; }
has() { printf '%s\n' "$OUT" | grep -qxF -- "$1"; }
want() { has "$1" || fail "falta la línea '$1' tras el último comando ($(flat))"; }
pick() { printf '%s\n' "$OUT" | grep -m1 -- "^$1"; }
field() { printf '%s\n' "$1" | tr ' ' '\n' | sed -n "s/^$2=//p" | head -1; }
ok() { run "$1" "${3:-120}"; want "$2"; }

# Las líneas de diferencias del último `fs diff`, ordenadas, separadas por '|'.
difflines() { printf '%s\n' "$OUT" | grep -E '^[-+MT] /' | LC_ALL=C sort | tr '\n' '|'; }
# diff_is "comando" "línea|línea|..." : el diff da exactamente esas líneas
# (en cualquier orden), `fs diff ok cambios=N` con N = cuántas son, y
# `(sin cambios)` si y solo si no hay ninguna.
diff_is() {
    local cmd=$1 exp=$2 got want_s n
    run "$cmd"
    if [ -z "$exp" ]; then
        want_s=""
        n=0
    else
        want_s=$(printf '%s\n' "$exp" | tr '|' '\n' | LC_ALL=C sort | tr '\n' '|')
        n=$(printf '%s\n' "$exp" | tr '|' '\n' | grep -c .)
    fi
    got=$(difflines)
    [ "$got" = "$want_s" ] || fail "$cmd: líneas '$got', esperaba '$want_s'"
    want "fs diff ok cambios=$n"
    if [ "$n" = 0 ]; then
        want "(sin cambios)"
    else
        has "(sin cambios)" && fail "$cmd: dijo (sin cambios) con $n cambios"
    fi
    return 0
}

# Lee `fs stat` (sin ruta) a T U L S V X Y H y comprueba que las cuentas
# cierren, incluido el scrub.
T=0 U=0 L=0 S=0 V=0 X=0 Y=0 H=0
stat_read() {
    run "fs stat"
    local a b
    a=$(pick "fs stat total=") || fail "fs stat sin la línea total: $(flat)"
    b=$(pick "fs stat vivo=") || fail "fs stat sin la línea vivo: $(flat)"
    T=$(field "$a" total); U=$(field "$a" usados); L=$(field "$a" libres); S=$(field "$a" snaps)
    V=$(field "$b" vivo); X=$(field "$b" solo_snaps); Y=$(field "$b" sistema); H=$(field "$b" huerfanos)
    STATOUT=$OUT
    [ "$T" = 1024 ] || fail "fs stat total=$T, esperaba 1024"
    [ $((U + L)) = "$T" ] || fail "fs stat: usados $U + libres $L != total $T"
    [ $((Y + V + X + H)) = "$U" ] || fail "fs stat: sistema $Y + vivo $V + solo_snaps $X + huerfanos $H != usados $U"
    [ "$Y" = 4 ] || fail "fs stat sistema=$Y, esperaba 4"
    [ "$H" = 0 ] || fail "fs stat huerfanos=$H, esperaba 0"
    local sc n
    run "fs scrub"
    sc=$(pick "fs scrub ok bloques=") || fail "fs scrub no dio ok: $(flat)"
    n=$(field "$sc" bloques)
    [ "$n" = $((2 + V + X)) ] || fail "fs scrub bloques=$n, y fs stat dice 2 + vivo $V + solo_snaps $X"
    OUT=$STATOUT
}
# Bloques distintos que verifica `fs scrub` (falla si no da ok).
nblocks() {
    run "fs scrub"
    local l
    l=$(pick "fs scrub ok bloques=") || fail "fs scrub no dio ok: $(flat)"
    field "$l" bloques
}
scrub_is() {
    local n
    n=$(nblocks)
    [ "$n" = "$1" ] || fail "$2: fs scrub bloques=$n, esperaba $1"
}
# Generación publicada: la mayor de los dos superbloques (bloques 2 y 3).
sbgen() {
    local a b
    a=$(dd if="$DATA" bs=512 skip=4 count=1 status=none | od -An -tu4 -j8 -N4 | tr -d ' \n')
    b=$(dd if="$DATA" bs=512 skip=6 count=1 status=none | od -An -tu4 -j8 -N4 | tr -d ' \n')
    if [ "$a" -gt "$b" ]; then echo "$a"; else echo "$b"; fi
}
gen_is() { local g; g=$(sbgen); [ "$g" = "$1" ] || fail "$2: generación $g, esperaba $1"; }
expect_cat() { run "fs cat $1"; want "fs live $2"; }
# `fs stat <ruta>` -> campo
st() { run "fs stat $1"; local l; l=$(pick "fs stat [a-z]* size=") || fail "fs stat $1: $(flat)"; field "$l" "$2"; }
bigr_ok() { run "fs bigr $1 $2"; printf '%s\n' "$OUT" | grep -q "^fs big r size=.* ok$" || fail "fs bigr $1 $2: $(flat)"; }
ents() { printf '%s\n' "$OUT" | grep -E '^fs (file|dir) ' | sed 's/^fs //; s/ /:/' | tr '\n' ' ' | sed 's/ $//'; }
# Un rechazo que no publica nada: misma generación antes y después.
nope() {
    local g0
    g0=$(sbgen)
    ok "$1" "$2"
    gen_is "$g0" "$1 no debía publicar"
}

# Cuántos snapshots hay (`fs snap` sin argumentos).
nsnaps() { run "fs snap"; local l; l=$(pick "fs snap list n=") || fail "fs snap sin n=: $(flat)"; field "$l" n; }
# Un recv o send que falla con su línea exacta y no publica nada.
reject() {
    local g0
    g0=$(sbgen)
    ok "$1" "$2"
    gen_is "$g0" "$1 no debía publicar"
}
# Un recv que falla: la línea exacta, sin commit, sin snapshot nuevo, y el
# scrub con la misma cuenta (nada huérfano).
recv_bad() {
    local cmd=$1 line=$2 b0 s0
    b0=$(nblocks)
    s0=$(nsnaps)
    reject "$cmd" "$line"
    [ "$(nsnaps)" = "$s0" ] || fail "$cmd: cambió la tabla de snapshots"
    run "fs snap s9 /raiz.txt"; want "fs fail 7"
    scrub_is "$b0" "$cmd"
}

# Huella de un snapshot (`fs huella`).
huella() {
    run "fs huella $1"
    local l
    l=$(pick "fs huella ok snap=$1 ") || fail "fs huella $1: $(flat)"
    field "$l" huella
}
# Los cambios de s1 a s2 (y de s1 a cualquier copia de s2).
CHANGES="M /docs/sub/b.txt|- /quita.txt|- /quitad|- /quitad/q.txt|T /tipo|T /tipod|+ /nuevo.txt|+ /nd|+ /nd/f.txt"

start_qemu
ok "fs format" "fs format ok"

# ============================================================ A. send -i, recv
ok "fs mkdir /docs" "fs mkdir ok"
ok "fs mkdir /docs/sub" "fs mkdir ok"
ok "fs mkdir /docs/sub/deep" "fs mkdir ok"
ok "fs write /docs/a.txt hola mundo" "fs write ok"
ok "fs write /docs/sub/b.txt contenido distinto" "fs write ok"
ok "fs write /docs/sub/deep/c.txt muy hondo" "fs write ok"
run "fs bigw /big 20 3"; pick "fs big w size=20480 crc=0x" > /dev/null || fail "fs bigw: $(flat)"
ok "fs mkdir /keep" "fs mkdir ok"
ok "fs write /keep/x.txt sin tocar" "fs write ok"
ok "fs write /quita.txt se va" "fs write ok"
ok "fs mkdir /quitad" "fs mkdir ok"
ok "fs write /quitad/q.txt se va con su dir" "fs write ok"
ok "fs write /tipo era archivo" "fs write ok"
ok "fs mkdir /tipod" "fs mkdir ok"
ok "fs write /tipod/z.txt era dir" "fs write ok"
ok "fs mkdir /tmp" "fs mkdir ok"
ok "fs snap s1" "fs snap ok"

ok "fs write /nuevo.txt nuevo" "fs write ok"
ok "fs mkdir /nd" "fs mkdir ok"
ok "fs write /nd/f.txt f nuevo" "fs write ok"
ok "fs write /docs/sub/b.txt contenido cambiado" "fs write ok"
ok "fs rm /quita.txt" "fs rm ok"
ok "fs rm -r /quitad" "fs rm -r ok"
ok "fs rm /tipo" "fs rm ok"
ok "fs mkdir /tipo" "fs mkdir ok"
ok "fs write /tipo/y.txt ahora dir" "fs write ok"
ok "fs rm -r /tipod" "fs rm -r ok"
ok "fs write /tipod ahora archivo" "fs write ok"
ok "fs snap s2" "fs snap ok"
diff_is "fs diff s1 s2" "$CHANGES"
stat_read
echo "ok   s1 -> s2: + (archivo y directorio), M, - (archivo y directorio), T (archivo->dir y dir->archivo)"

H1=$(huella s1)
H2=$(huella s2)
case "$H1$H2" in 0x*0x*) ;; *) fail "fs huella s1 / s2 no dieron una huella: '$H1' '$H2'" ;; esac
[ "$H1" != "$H2" ] || fail "s1 y s2 con la misma huella ($H1)"

g=$(sbgen)
run "fs send s2 /tmp/full.zfs"
l=$(pick "fs send ok snap=s2 nodos=17 ") || fail "fs send s2: $(flat)"
FULL=$(field "$l" bytes)
gen_is $((g + 1)) "fs send s2: un solo commit"
g=$(sbgen)
run "fs send -i s1 s2 /tmp/inc.zfs"
l=$(pick "fs send ok snap=s2 base=s1 ") || fail "fs send -i s1 s2: $(flat)"
[ "$(field "$l" registros)" = 17 ] || fail "fs send -i: registros=$(field "$l" registros), esperaba 17 ($l)"
INC=$(field "$l" bytes)
[ "$INC" = 298 ] || fail "fs send -i: bytes=$INC, esperaba 298 ($l)"
[ "$(field "$l" huella)" = "$H1" ] || fail "fs send -i: huella=$(field "$l" huella), fs huella s1 da $H1"
gen_is $((g + 1)) "fs send -i: un solo commit"
[ "$(st /tmp/inc.zfs size)" = 298 ] || fail "el archivo del flujo incremental no mide 298"
[ "$INC" -lt "$FULL" ] || fail "el incremental ($INC) no es menor que el entero ($FULL)"
[ $((INC * 10)) -lt "$FULL" ] || fail "el incremental ($INC) no es ni un décimo del entero ($FULL)"
echo "ok   fs send -i s1 s2: 17 registros, $INC bytes (60 + 234 + 4) contra $FULL del flujo entero; huella de s1 $H1 en la cabecera; un commit"

b0=$(nblocks)
g=$(sbgen)
ok "fs recv /tmp/inc.zfs s3" "fs recv ok snap=s3 base=s1 registros=17 bloques=20 bytes=298"
gen_is $((g + 1)) "fs recv incremental: un solo commit"
scrub_is $((b0 + 20)) "fs recv incremental: 20 bloques nuevos"
stat_read
run "fs snap"
l3=$(pick "fs snap list s3 ") || fail "fs snap no lista s3: $(flat)"
printf '%s\n' "$l3" | grep -q " origen=recv$" || fail "s3 no es recibido: $l3"
R3=$(field "$l3" root)
diff_is "fs diff s2 s3" ""
diff_is "fs diff s3 s2" ""
diff_is "fs diff s1 s3" "$CHANGES"
[ "$(huella s3)" = "$H2" ] || fail "la huella de s3 no es la de s2 ($H2)"
run "fs snap s3 /docs/a.txt"; want "fs snap hola mundo"
run "fs snap s3 /docs/sub/b.txt"; want "fs snap contenido cambiado"
run "fs snap s3 /docs/sub/deep/c.txt"; want "fs snap muy hondo"
run "fs snap s3 /keep/x.txt"; want "fs snap sin tocar"
run "fs snap s3 /nuevo.txt"; want "fs snap nuevo"
run "fs snap s3 /nd/f.txt"; want "fs snap f nuevo"
run "fs snap s3 /tipo/y.txt"; want "fs snap ahora dir"
run "fs snap s3 /tipod"; want "fs snap ahora archivo"
run "fs snap s3 /quita.txt"; want "fs fail 7"
run "fs snap s3 /quitad/q.txt"; want "fs fail 7"
echo "ok   fs recv incremental s3: 20 bloques nuevos (menos que los 42 del archivo de 20 KiB: COW compartido con s1), un commit, diff s2 s3 y s3 s2 en 0, diff s1 s3 = diff s1 s2, huella de s3 = huella de s2"

# El flujo entero sigue como en FS-05 y necesita mucho más.
b0=$(nblocks)
run "fs recv /tmp/full.zfs s4"
l=$(pick "fs recv ok snap=s4 nodos=17 ") || fail "fs recv full: $(flat)"
FB=$(field "$l" bloques)
[ "$FB" -gt 62 ] || fail "el recv entero necesitó $FB bloques"
scrub_is $((b0 + FB)) "fs recv entero"
diff_is "fs diff s2 s4" ""
[ "$(huella s4)" = "$H2" ] || fail "la huella de s4 no es la de s2"
ok "fs snap del s4" "fs snap del ok"
scrub_is "$b0" "fs snap del s4"
echo "ok   flujo entero (FS-05) de s2: $FULL bytes, $FB bloques al recibirlo contra 20 del incremental"

# ============================================================ B. corrupción
mk() { ok "fs cp /tmp/inc.zfs $1" "fs cp ok"; }
mk /tmp/m
ok "fs poke /tmp/m 40 1" "fs poke ok size=298"
recv_bad "fs recv /tmp/m s9" "fs recv fail 76 stream-crc-cabecera"
ok "fs poke /tmp/m 40 1" "fs poke ok size=298"
ok "fs poke /tmp/m 52 1" "fs poke ok size=298"
recv_bad "fs recv /tmp/m s9" "fs recv fail 76 stream-crc-cabecera"
ok "fs poke /tmp/m 52 1" "fs poke ok size=298"
ok "fs recv /tmp/m s9" "fs recv ok snap=s9 base=s1 registros=17 bloques=20 bytes=298"
diff_is "fs diff s2 s9" ""
ok "fs snap del s9" "fs snap del ok"
echo "ok   cabecera incremental: 1 byte (nombre de base, huella) da 76; deshecho, el mismo archivo se recibe"
mk /tmp/m
ok "fs poke /tmp/m 100 1" "fs poke ok size=298"
recv_bad "fs recv /tmp/m s9" "fs recv fail 64 stream-crc"
mk /tmp/m
ok "fs poke /tmp/m 297 128" "fs poke ok size=298"
recv_bad "fs recv /tmp/m s9" "fs recv fail 64 stream-crc"
mk /tmp/m
ok "fs poke /tmp/m 8 2" "fs poke ok size=298"
recv_bad "fs recv /tmp/m s9" "fs recv fail 64 stream-crc"
echo "ok   payload y CRC final: 64; flags (deja de ser incremental): 64"
mk /tmp/m
ok "fs trunc /tmp/m 297" "fs trunc ok size=297"
recv_bad "fs recv /tmp/m s9" "fs recv fail 62 stream-truncado"
ok "fs trunc /tmp/m 63" "fs trunc ok size=63"
recv_bad "fs recv /tmp/m s9" "fs recv fail 62 stream-truncado"
ok "fs trunc /tmp/m 0" "fs trunc ok size=0"
recv_bad "fs recv /tmp/m s9" "fs recv fail 62 stream-truncado"
echo "ok   truncado (1 byte menos, por debajo de la cabecera de 60, vacío): 62"
mk /tmp/m
ok "fs poke /tmp/m 60 1" "fs poke ok size=298"
ok "fs reseal /tmp/m" "fs reseal ok size=298"
recv_bad "fs recv /tmp/m s9" "fs recv fail 75 ops-malformadas"
mk /tmp/m
ok "fs poke /tmp/m 12 1" "fs poke ok size=298"
ok "fs reseal /tmp/m" "fs reseal ok size=298"
recv_bad "fs recv /tmp/m s9" "fs recv fail 75 ops-malformadas"
mk /tmp/m
ok "fs poke /tmp/m 83 3" "fs poke ok size=298"
ok "fs reseal /tmp/m" "fs reseal ok size=298"
recv_bad "fs recv /tmp/m s9" "fs recv fail 75 ops-malformadas"
echo "ok   operaciones malas con los CRC buenos (raíz que no es D, cuenta de registros, '=' con otro tipo que la base): 75"
mk /tmp/m
ok "fs poke /tmp/m 52 1" "fs poke ok size=298"
ok "fs reseal /tmp/m" "fs reseal ok size=298"
recv_bad "fs recv /tmp/m s9" "fs recv fail 74 base-huella"
mk /tmp/m
ok "fs poke /tmp/m 37 3" "fs poke ok size=298"
ok "fs reseal /tmp/m" "fs reseal ok size=298"
recv_bad "fs recv /tmp/m s9" "fs recv fail 74 base-huella"
mk /tmp/m
ok "fs poke /tmp/m 37 6" "fs poke ok size=298"
ok "fs reseal /tmp/m" "fs reseal ok size=298"
recv_bad "fs recv /tmp/m s9" "fs recv fail 73 base-inexistente"
echo "ok   con los CRC rehechos: otra huella 74, base s2 (existe, otra huella) 74, base s7 (no existe) 73"
ok "fs rvfault 10" "fs rvfault ok n=10"
recv_bad "fs recv /tmp/inc.zfs s9" "fs recv fail 72 falla-inyectada"
stat_read
recv_bad "fs recv /tmp/inc.zfs s3" "fs recv fail 57 destino-existe"
diff_is "fs diff s2 s3" ""
stat_read
echo "ok   (B) falla inyectada a mitad (72) y destino existente (57): sin commit, sin huérfanos; s3 intacto"

# ============================================================ C. base y códigos
reject "fs send -i" "fs send fail 50 argumentos"
reject "fs send -i s1" "fs send fail 50 argumentos"
reject "fs send -i s1 s2" "fs send fail 50 argumentos"
reject "fs send -i s1 s2 /tmp/x de-mas" "fs send fail 50 argumentos"
reject "fs send -i nombre-largo s2 /tmp/x" "fs send fail 77 base-nombre"
reject "fs send -i s1 nombre-largo /tmp/x" "fs send fail 51 origen-nombre"
reject "fs send -i nosuch s2 /tmp/x" "fs send fail 73 base-inexistente"
reject "fs send -i s1 nosuch /tmp/x" "fs send fail 52 origen-inexistente"
reject "fs send -i s1 s2 /tmp" "fs send fail 55 ruta-directorio"
reject "fs huella nosuch" "fs huella fail 52 origen-inexistente"
echo "ok   fs send -i: argumentos 50, base-nombre 77, origen-nombre 51, base-inexistente 73, origen-inexistente 52, ruta 55"

ok "fs snap del s1" "fs snap del ok"
recv_bad "fs recv /tmp/inc.zfs s9" "fs recv fail 73 base-inexistente"
ok "fs write /docs/a.txt hola otra vez" "fs write ok"
ok "fs snap s1" "fs snap ok"
[ "$(huella s1)" != "$H1" ] || fail "el s1 nuevo tiene la huella del viejo"
recv_bad "fs recv /tmp/inc.zfs s9" "fs recv fail 74 base-huella"
diff_is "fs diff s2 s3" ""
[ "$(huella s3)" = "$H2" ] || fail "s3 cambió al borrar su base"
stat_read
echo "ok   (C) base borrada 73; otro s1 con otro contenido 74; sin snapshot nuevo; s3 entero sin su base, scrub limpio"
SCRUB1=$(nblocks)
G3=$(field "$l3" gen)

# ============================================================ D. dos arranques
stop_qemu
start_qemu
run "fs snap"
want "fs snap list s3 gen=$G3 root=$R3 origen=recv"
diff_is "fs diff s2 s3" ""
diff_is "fs diff s3 s2" ""
[ "$(huella s3)" = "$H2" ] || fail "tras reiniciar, la huella de s3 no es la de s2"
scrub_is "$SCRUB1" "tras reiniciar"
run "fs snap s3 /tipod"; want "fs snap ahora archivo"
run "fs snap s3 /docs/sub/b.txt"; want "fs snap contenido cambiado"
stat_read
ok "fs rollback s3" "fs rollback ok"
bigr_ok /big 3
run "fs ls /"; [ "$(ents)" = "dir:docs file:big dir:keep dir:tmp file:nuevo.txt dir:nd dir:tipo file:tipod" ] || fail "fs ls / tras rollback s3: $(ents)"
diff_is "fs diff s3" ""
stat_read
echo "ok   (D) segundo arranque: s3 sigue (recibido, raíz $R3, gen $G3), diff s2 s3 en 0, huella y scrub iguales; rollback a s3 da el árbol con el orden de s2 y el 20 KiB"

stop_qemu
echo "ok   FS-06: fs send -i y fs recv incremental"
