#!/usr/bin/env bash
# FS-05: `fs send <snap> <ruta>` y `fs recv <ruta> <snap>` (flujo LFS5 con
# CRC32 de punta a punta, docs/fs.md «Send y recv (FS-05)»), sobre FS v2.
#
# A. Un árbol con directorios anidados (3 niveles), dos directorios vacíos, un
#    archivo vacío, archivos con contenido distinto y uno de 20 KiB con bloque
#    indirecto; snapshot s1. `fs send s1 /tmp/s1.zfs` da el largo exacto
#    (20692 bytes, 12 nodos) en un commit; `fs recv /tmp/s1.zfs s2` necesita
#    exactamente 61 bloques (el scrub sube 61), en un commit; `fs diff s1 s2`
#    y `fs diff s2 s1` dan 0 cambios con raíces distintas; s2 se lee (`fs snap
#    s2 <ruta>`) y `fs snap` lo lista como recibido. Control negativo: un
#    archivo con otro contenido y el mismo tamaño sí sale como `M`.
# B. Corrupción y flujos malos, cada uno con su código y sin publicar nada (la
#    generación, la tabla de snapshots y el scrub no cambian; s1 y s2 siguen
#    iguales): 1 byte cambiado en la cabecera (64), en el payload (64), en el
#    CRC final (64), en la magia (60); versión 2 con los CRC rehechos (61) y
#    sin rehacer (64); truncado por 1 byte, a 30 bytes y vacío (62);
#    estructura mala con CRC bueno (63: tipo, nombre con '/', cuenta de
#    registros). Las mutaciones reescriben el archivo con `fs poke`/`fs
#    trunc`/`fs reseal` (bloques nuevos con su CRC de bloque): la lectura del
#    fs pasa y lo que falla es el CRC del flujo.
# C. Los demás códigos: argumentos (50), origen-nombre (51), origen-inexistente
#    (52), ruta inválida (53), inexistente (54), directorio (55), por archivo
#    (56), destino existente (57), reservado live/del/rm (58), nombre (59),
#    disco lleno (65, send y recv), demasiado grande (66), tabla de 8
#    snapshots llena (67) y una falla inyectada a mitad de la reconstrucción
#    (72): no publica, no deja bloques huérfanos ni el snapshot.
# D. Dos arranques: con el mismo data.img, s2 sigue en `fs snap`, `fs diff s1
#    s2` sigue en 0 y el scrub da la misma cuenta; `fs rollback s2` trae el
#    árbol con los bytes exactos (20 KiB con su patrón).
# E. Un disco sin formato: send y recv dan 68 (sin-fs).
#
# La generación se lee del data.img (offset 8 de los LBA 4 y 6) con dd y od.
# Sin `sleep` como sincronización: cada comando espera su prompt en COM1.
# Uso: tests/qemu_fs05_test.sh [imagen]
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

start_qemu
ok "fs format" "fs format ok"

# ============================================================ A. send y recv
ok "fs mkdir /docs" "fs mkdir ok"
ok "fs mkdir /docs/sub" "fs mkdir ok"
ok "fs mkdir /docs/sub/deep" "fs mkdir ok"
ok "fs mkdir /vacio" "fs mkdir ok"
ok "fs mkdir /tmp" "fs mkdir ok"
ok "fs create /docs/nada" "fs create ok"
ok "fs write /docs/a.txt hola mundo" "fs write ok"
ok "fs write /docs/sub/b.txt contenido distinto" "fs write ok"
ok "fs write /docs/sub/deep/c.txt muy hondo" "fs write ok"
ok "fs write /raiz.txt en la raiz" "fs write ok"
run "fs bigw /big 20 3"; pick "fs big w size=20480 crc=0x" > /dev/null || fail "fs bigw: $(flat)"
ok "fs snap s1" "fs snap ok"
stat_read
g=$(sbgen)
run "fs send s1 /tmp/s1.zfs"
l=$(pick "fs send ok snap=s1 ") || fail "fs send: $(flat)"
[ "$(field "$l" nodos)" = 12 ] || fail "fs send: nodos=$(field "$l" nodos), esperaba 12 ($l)"
[ "$(field "$l" bytes)" = 20692 ] || fail "fs send: bytes=$(field "$l" bytes), esperaba 20692 ($l)"
CRC1=$(field "$l" crc)
gen_is $((g + 1)) "fs send: un solo commit"
[ "$(st /tmp/s1.zfs size)" = 20692 ] || fail "el archivo del flujo no mide 20692"
run "fs snap s1 /docs/a.txt"; want "fs snap hola mundo"
echo "ok   fs send s1: 12 nodos, 20692 bytes (40 de cabecera + 20648 de registros + 4 de CRC), crc=$CRC1, un commit"

b0=$(nblocks)
g=$(sbgen)
ok "fs recv /tmp/s1.zfs s2" "fs recv ok snap=s2 nodos=12 bloques=61 bytes=20692"
gen_is $((g + 1)) "fs recv: un solo commit"
scrub_is $((b0 + 61)) "fs recv: 61 bloques nuevos"
stat_read
run "fs snap"
want "fs snap list n=2"
l1=$(pick "fs snap list s1 ") || fail "fs snap no lista s1: $(flat)"
l2=$(pick "fs snap list s2 ") || fail "fs snap no lista s2: $(flat)"
printf '%s\n' "$l1" | grep -q " origen=local$" || fail "s1 no es local: $l1"
printf '%s\n' "$l2" | grep -q " origen=recv$" || fail "s2 no es recibido: $l2"
R1=$(field "$l1" root); R2=$(field "$l2" root)
[ "$R1" != "$R2" ] || fail "s2 comparte la raíz con s1 ($R1)"
diff_is "fs diff s1 s2" ""
diff_is "fs diff s2 s1" ""
run "fs snap s2 /docs/a.txt"; want "fs snap hola mundo"
run "fs snap s2 /docs/sub/b.txt"; want "fs snap contenido distinto"
run "fs snap s2 /docs/sub/deep/c.txt"; want "fs snap muy hondo"
run "fs snap s2 /raiz.txt"; want "fs snap en la raiz"
run "fs snap s2 /docs/nada"; want "fs empty"
run "fs snap s2 /vacio/x"; want "fs fail 7"
echo "ok   fs recv s2: 61 bloques nuevos, un commit, raíz $R2 != $R1, fs diff s1 s2 y s2 s1 sin cambios, archivos leídos de s2"

# Control negativo: mismo tamaño, otro contenido.
ok "fs write /docs/a.txt hola mundx" "fs write ok"
ok "fs snap s3" "fs snap ok"
run "fs send s3 /tmp/s3.zfs"; pick "fs send ok snap=s3 nodos=13 " > /dev/null || fail "fs send s3: $(flat)"
run "fs recv /tmp/s3.zfs s4"; pick "fs recv ok snap=s4 nodos=13 " > /dev/null || fail "fs recv s4: $(flat)"
diff_is "fs diff s1 s4" "M /docs/a.txt|+ /tmp/s1.zfs"
diff_is "fs diff s2 s4" "M /docs/a.txt|+ /tmp/s1.zfs"
diff_is "fs diff s3 s4" ""
run "fs send s2 /tmp/s2.zfs"
l=$(pick "fs send ok snap=s2 ") || fail "fs send s2: $(flat)"
[ "$(field "$l" bytes)" = 20692 ] || fail "fs send s2: $l"
ok "fs snap del s3" "fs snap del ok"
ok "fs snap del s4" "fs snap del ok"
run "fs rm /tmp/s3.zfs"
ok "fs write /docs/a.txt hola mundo" "fs write ok"
stat_read
echo "ok   control: a.txt con el mismo tamaño y otro texto sale como M contra s1 y s2; s3 contra su copia s4, sin cambios; s2 se reenvía con el mismo largo"

# ============================================================ B. corrupción
mk() { ok "fs cp /tmp/s1.zfs $1" "fs cp ok"; }
mk /tmp/m
ok "fs poke /tmp/m 30 1" "fs poke ok size=20692"
recv_bad "fs recv /tmp/m s9" "fs recv fail 64 stream-crc"
ok "fs poke /tmp/m 30 1" "fs poke ok size=20692"
ok "fs poke /tmp/m 12 1" "fs poke ok size=20692"
recv_bad "fs recv /tmp/m s9" "fs recv fail 64 stream-crc"
ok "fs poke /tmp/m 12 1" "fs poke ok size=20692"
ok "fs recv /tmp/m s9" "fs recv ok snap=s9 nodos=12 bloques=61 bytes=20692"
ok "fs snap del s9" "fs snap del ok"
echo "ok   cabecera: 1 byte (nombre, cuenta de registros) da 64; deshecho, el mismo archivo vuelve a recibirse"
mk /tmp/m
ok "fs poke /tmp/m 45 1" "fs poke ok size=20692"
recv_bad "fs recv /tmp/m s9" "fs recv fail 64 stream-crc"
mk /tmp/m
ok "fs poke /tmp/m 10000 128" "fs poke ok size=20692"
recv_bad "fs recv /tmp/m s9" "fs recv fail 64 stream-crc"
mk /tmp/m
ok "fs poke /tmp/m 20691 1" "fs poke ok size=20692"
recv_bad "fs recv /tmp/m s9" "fs recv fail 64 stream-crc"
mk /tmp/m
ok "fs poke /tmp/m 20688 64" "fs poke ok size=20692"
recv_bad "fs recv /tmp/m s9" "fs recv fail 64 stream-crc"
echo "ok   payload (registro y datos del archivo de 20 KiB) y CRC final: 1 bit da 64"
mk /tmp/m
ok "fs poke /tmp/m 0 1" "fs poke ok size=20692"
recv_bad "fs recv /tmp/m s9" "fs recv fail 60 stream-magia"
mk /tmp/m
ok "fs poke /tmp/m 4 3" "fs poke ok size=20692"
recv_bad "fs recv /tmp/m s9" "fs recv fail 64 stream-crc"
ok "fs reseal /tmp/m" "fs reseal ok size=20692"
recv_bad "fs recv /tmp/m s9" "fs recv fail 61 stream-version"
echo "ok   magia 60; versión 2 sin rehacer el CRC 64, con el CRC rehecho 61"
mk /tmp/m
ok "fs trunc /tmp/m 20691" "fs trunc ok size=20691"
recv_bad "fs recv /tmp/m s9" "fs recv fail 62 stream-truncado"
ok "fs trunc /tmp/m 30" "fs trunc ok size=30"
recv_bad "fs recv /tmp/m s9" "fs recv fail 62 stream-truncado"
ok "fs trunc /tmp/m 0" "fs trunc ok size=0"
recv_bad "fs recv /tmp/m s9" "fs recv fail 62 stream-truncado"
echo "ok   truncado (1 byte menos, 30 bytes, vacío): 62"
mk /tmp/m
ok "fs poke /tmp/m 40 3" "fs poke ok size=20692"
ok "fs reseal /tmp/m" "fs reseal ok size=20692"
recv_bad "fs recv /tmp/m s9" "fs recv fail 63 stream-malformado"
mk /tmp/m
ok "fs poke /tmp/m 48 75" "fs poke ok size=20692"
ok "fs reseal /tmp/m" "fs reseal ok size=20692"
recv_bad "fs recv /tmp/m s9" "fs recv fail 63 stream-malformado"
mk /tmp/m
ok "fs poke /tmp/m 12 1" "fs poke ok size=20692"
ok "fs reseal /tmp/m" "fs reseal ok size=20692"
recv_bad "fs recv /tmp/m s9" "fs recv fail 63 stream-malformado"
mk /tmp/m
ok "fs poke /tmp/m 8 1" "fs poke ok size=20692"
ok "fs reseal /tmp/m" "fs reseal ok size=20692"
recv_bad "fs recv /tmp/m s9" "fs recv fail 63 stream-malformado"
echo "ok   estructura mala con los CRC buenos (raíz que no es directorio, nombre con /, cuenta de registros, flags): 63"
diff_is "fs diff s1 s2" ""
stat_read
echo "ok   (B) ningún flujo malo publicó ni dejó bloques: s1 y s2 intactos, sin huérfanos"

# ============================================================ C. códigos
recv_bad "fs recv" "fs recv fail 50 argumentos"
recv_bad "fs recv /tmp/s1.zfs" "fs recv fail 50 argumentos"
recv_bad "fs recv /tmp/s1.zfs s9 de-mas" "fs recv fail 50 argumentos"
reject "fs send" "fs send fail 50 argumentos"
reject "fs send s1" "fs send fail 50 argumentos"
reject "fs send s1 /tmp/x de-mas" "fs send fail 50 argumentos"
reject "fs send s1 /tmp/0123456789012345678901234567890123456789012345678901234567890" "fs send fail 50 argumentos"
reject "fs send nombre-largo /tmp/x" "fs send fail 51 origen-nombre"
reject "fs send nosuch /tmp/x" "fs send fail 52 origen-inexistente"
reject "fs send live /tmp/x" "fs send fail 52 origen-inexistente"
reject "fs send s1 /tmp//x" "fs send fail 53 ruta-invalida"
reject "fs send s1 /tmp/../x" "fs send fail 53 ruta-invalida"
reject "fs send s1 /tmp/nombre-de-mas-de-15" "fs send fail 53 ruta-invalida"
reject "fs send s1 /nodir/x" "fs send fail 54 ruta-inexistente"
reject "fs send s1 /tmp" "fs send fail 55 ruta-directorio"
reject "fs send s1 /" "fs send fail 55 ruta-directorio"
reject "fs send s1 /raiz.txt/x" "fs send fail 56 ruta-por-archivo"
recv_bad "fs recv /tmp//x s9" "fs recv fail 53 ruta-invalida"
recv_bad "fs recv /tmp/nosuch s9" "fs recv fail 54 ruta-inexistente"
recv_bad "fs recv /nodir/x s9" "fs recv fail 54 ruta-inexistente"
recv_bad "fs recv /tmp s9" "fs recv fail 55 ruta-directorio"
recv_bad "fs recv /raiz.txt/x s9" "fs recv fail 56 ruta-por-archivo"
recv_bad "fs recv /tmp/s1.zfs s1" "fs recv fail 57 destino-existe"
recv_bad "fs recv /tmp/s1.zfs s2" "fs recv fail 57 destino-existe"
recv_bad "fs recv /tmp/s1.zfs live" "fs recv fail 58 destino-reservado"
recv_bad "fs recv /tmp/s1.zfs del" "fs recv fail 58 destino-reservado"
recv_bad "fs recv /tmp/s1.zfs rm" "fs recv fail 58 destino-reservado"
recv_bad "fs recv /tmp/s1.zfs nombre-largo" "fs recv fail 59 destino-nombre"
echo "ok   argumentos 50, origen 51/52, rutas 53/54/55/56, destino 57/58/59: ninguno publica"

# Falla inyectada a mitad de la reconstrucción (la asignación 30 de 61).
ok "fs rvfault 30" "fs rvfault ok n=30"
recv_bad "fs recv /tmp/s1.zfs s9" "fs recv fail 72 falla-inyectada"
stat_read
ok "fs recv /tmp/s1.zfs s9" "fs recv ok snap=s9 nodos=12 bloques=61 bytes=20692"
diff_is "fs diff s1 s9" ""
ok "fs snap del s9" "fs snap del ok"
echo "ok   falla a mitad de la reconstrucción (72): sin commit, sin s9, sin huérfanos; el siguiente recv entra"

# Demasiado grande: un snapshot con un archivo de 72 KiB no cabe en un flujo.
run "fs bigw /huge 72 1"; pick "fs big w size=73728 " > /dev/null || fail "fs bigw /huge: $(flat)"
ok "fs snap s5" "fs snap ok"
reject "fs send s5 /tmp/s5.zfs" "fs send fail 66 demasiado-grande"
ok "fs snap del s5" "fs snap del ok"
ok "fs rm /huge" "fs rm ok"

# Tabla de snapshots llena.
for s in t3 t4 t5 t6 t7 t8; do ok "fs snap $s" "fs snap ok"; done
[ "$(nsnaps)" = 8 ] || fail "esperaba 8 snapshots"
recv_bad "fs recv /tmp/s1.zfs s9" "fs recv fail 67 snaps-llena"
for s in t3 t4 t5 t6 t7 t8; do ok "fs snap del $s" "fs snap del ok"; done

# Disco lleno: archivos de 72 KiB y después de 1 KiB hasta que no entra nada.
ok "fs mkdir /fill" "fs mkdir ok"
i=0
while :; do
    i=$((i + 1)); [ $i -le 20 ] || fail "el disco no se llenó con 20 archivos de 72 KiB"
    run "fs bigw /fill/g$i 72 $i"
    has "fs fail 6" && break
    pick "fs big w size=73728 " > /dev/null || fail "fs bigw /fill/g$i: $(flat)"
done
i=0
while :; do
    i=$((i + 1)); [ $i -le 60 ] || fail "el disco no se llenó con 60 archivos de 1 KiB"
    run "fs bigw /fill/k$i 1 $i"
    has "fs fail 6" && break
    pick "fs big w size=1024 " > /dev/null || fail "fs bigw /fill/k$i: $(flat)"
done
stat_read
echo "ok   disco lleno: libres=$L"
recv_bad "fs recv /tmp/s1.zfs s9" "fs recv fail 65 sin-espacio"
reject "fs send s1 /tmp/s1b.zfs" "fs send fail 65 sin-espacio"
stat_read
ok "fs rm -r /fill" "fs rm -r ok"
stat_read
diff_is "fs diff s1 s2" ""
echo "ok   (C) demasiado grande 66, tabla llena 67, disco lleno 65 (send y recv): sin publicar, sin huérfanos"
SCRUB1=$(nblocks)

# ============================================================ D. dos arranques
stop_qemu
start_qemu
run "fs snap"
want "fs snap list n=2"
want "fs snap list s2 gen=$(field "$l2" gen) root=$R2 origen=recv"
diff_is "fs diff s1 s2" ""
diff_is "fs diff s2 s1" ""
scrub_is "$SCRUB1" "tras reiniciar"
run "fs snap s2 /docs/sub/deep/c.txt"; want "fs snap muy hondo"
stat_read
ok "fs rollback s2" "fs rollback ok"
expect_cat /docs/a.txt "hola mundo"
expect_cat /raiz.txt "en la raiz"
run "fs cat /docs/nada"; want "fs empty"
run "fs ls /vacio"; [ -z "$(ents)" ] || fail "/vacio no está vacío: $(ents)"
run "fs ls /docs"; [ "$(ents)" = "dir:sub file:nada file:a.txt" ] || fail "fs ls /docs: $(ents)"
run "fs ls /"; [ "$(ents)" = "dir:docs dir:vacio dir:tmp file:raiz.txt file:big" ] || fail "fs ls /: $(ents)"
bigr_ok /big 3
diff_is "fs diff s2" ""
stat_read
echo "ok   (D) segundo arranque: s2 sigue (recibido, misma raíz), diff s1 s2 en 0, scrub igual ($SCRUB1); rollback a s2 da el árbol exacto con el 20 KiB"

# ============================================================ E. sin formato
stop_qemu
dd if=/dev/zero of="$DATA" bs=512 count=2048 status=none
start_qemu
ok "fs send s1 /x" "fs send fail 68 sin-fs"
ok "fs recv /x s2" "fs recv fail 68 sin-fs"
echo "ok   (E) disco sin formato: 68 en send y en recv"

stop_qemu
echo "ok   FS-05: fs send y fs recv"
