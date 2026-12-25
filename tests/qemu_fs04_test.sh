#!/usr/bin/env bash
# FS-04: `fs cp`, `fs mv` atómico (copy-on-write, un solo commit) y
# `fs rm -r` seguro, sobre FS v2.
#
# A. `fs cp`: un archivo chico y uno de 14 KiB con bloque indirecto (`fs bigw`)
#    con el contenido exacto (`fs cat`, `fs bigr` con el mismo CRC), bloques e
#    inodo propios (`fs stat`), un commit por copia (la generación del
#    superbloque sube 1) y +2 / +30 bloques en el scrub. Cambiar la copia no
#    cambia el origen ni al revés, y un snapshot sigue viendo lo de antes
#    (`fs diff`, `fs snap <n> <ruta>`, `fs rollback`). Un destino archivo se
#    reemplaza. Errores, uno por causa: 7, 11, 21, 22, 23, 30, 31, 32, 33, 34,
#    35, 40, 41, 42, 43 (directorio de 64 entradas) y 6 (disco lleno): ninguno
#    publica (la generación y el scrub no cambian, sin fugas).
# B. `fs mv`: un archivo entre subdirectorios (mismo inodo, sin copiar), un
#    directorio con contenido (12 KiB con indirecto) a otro subdirectorio, un
#    renombre en el mismo directorio y un directorio vacío pisado; cada uno es
#    un commit. Con un snapshot encima, el snapshot sigue igual (`fs diff`
#    exacto). Rechazos, uno por causa: 21, 38 (dentro de sí mismo y de su
#    subárbol), 36, 37, 14, 7, 41, 42, 22, 31, 32, 23, 33, 30, 40, 11. Mover
#    algo sobre sí mismo no hace nada. Persiste tras reiniciar QEMU.
# C. `fs rm -r` con un snapshot tomado antes: borra el árbol vivo, libera
#    exactamente los 6 bloques que no compartía (fs stat), el snapshot queda
#    intacto (`fs diff` exacto, `fs snap pre <ruta>`, `fs rollback` con el
#    patrón de 20 KiB), y al borrar el snapshot el scrub vuelve a la cuenta de
#    antes. `fs rm -r /`, /zonas, ruta con `..` y ruta inexistente se
#    rechazan con códigos distintos sin publicar.
# D. Cuota de zona (ZONA-QUOTA-01): `fs cp` y `fs mv` hacia /zonas/<zona> con
#    dquota dan 44 (cuota-de-zona) sin publicar si no caben; dentro de la misma
#    zona y hacia afuera pasan.
#
# La generación se lee del data.img (offset 8 de los LBA 4 y 6: bloques 2 y 3)
# con dd y od. Sin `sleep` como sincronización: cada comando espera su prompt
# en COM1.
# Uso: tests/qemu_fs04_test.sh [imagen]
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
mf() {
    local f=$1 l
    shift
    run "fs rm $f"
    for l in "$@"; do ok "fs append $f $l" "fs append ok"; done
}

start_qemu

# ====================================================================== A. cp
ok "fs format" "fs format ok"
ok "fs mkdir /a" "fs mkdir ok"
ok "fs mkdir /b" "fs mkdir ok"
ok "fs write /a/f hola mundo" "fs write ok"
n=$(nblocks); g=$(sbgen)
ok "fs cp /a/f /b/g" "fs cp ok"
gen_is $((g + 1)) "fs cp de un archivo chico: un solo commit"
scrub_is $((n + 3)) "fs cp chico: inodo y un bloque de datos nuevos, y /b pasa de 0 a 1 bloque de directorio"
expect_cat /b/g "hola mundo"
expect_cat /a/f "hola mundo"
ia=$(st /a/f ino); fa=$(st /a/f first)
ib=$(st /b/g ino); fb=$(st /b/g first)
[ "$ia" != "$ib" ] && [ "$fa" != "$fb" ] || fail "la copia comparte inodo o bloque: ino $ia/$ib first $fa/$fb"
ok "fs snap s0" "fs snap ok"
ok "fs write /b/g cambio" "fs write ok"
expect_cat /a/f "hola mundo"
ok "fs write /a/f origen nuevo" "fs write ok"
expect_cat /b/g "cambio"
run "fs snap s0 /a/f"; want "fs snap hola mundo"
run "fs snap s0 /b/g"; want "fs snap hola mundo"
diff_is "fs diff s0" "M /a/f|M /b/g"
echo "ok   (A1) fs cp chico: contenido exacto, inodo y bloque propios, un commit, +3 bloques (inodo, dato, primer bloque de /b); cambiar copia u origen no toca al otro ni al snapshot"

run "fs bigw /a/big 14 3"
wl=$(pick "fs big w size=14336 crc=") || fail "fs bigw /a/big 14: $(flat)"
crc=$(field "$wl" crc)
n=$(nblocks); g=$(sbgen)
ok "fs cp /a/big /b/big" "fs cp ok"
gen_is $((g + 1)) "fs cp de 14 KiB: un solo commit"
scrub_is $((n + 30)) "fs cp de 14 KiB: 28 datos + indirecto + inodo"
ok "fs bigr /b/big 3" "fs big r size=14336 crc=$crc ok"
ok "fs bigr /a/big 3" "fs big r size=14336 crc=$crc ok"
[ "$(st /b/big blocks)" = 28 ] || fail "la copia grande no tiene 28 bloques: $(flat)"
[ "$(st /a/big ino)" != "$(st /b/big ino)" ] || fail "la copia grande comparte inodo"
[ "$(st /a/big first)" != "$(st /b/big first)" ] || fail "la copia grande comparte el primer bloque"
ok "fs snap s1" "fs snap ok"
run "fs bigw /b/big 12 5"; pick "fs big w size=12288 crc=" >/dev/null || fail "fs bigw /b/big 12: $(flat)"
bigr_ok /a/big 3
bigr_ok /b/big 5
run "fs bigw /a/big 16 9"; pick "fs big w size=16384" >/dev/null || fail "fs bigw /a/big 16: $(flat)"
bigr_ok /b/big 5
bigr_ok /a/big 9
diff_is "fs diff s1" "M /a/big|M /b/big"
ok "fs rollback s1" "fs rollback ok"
ok "fs bigr /a/big 3" "fs big r size=14336 crc=$crc ok"
ok "fs bigr /b/big 3" "fs big r size=14336 crc=$crc ok"
expect_cat /b/g "cambio"
expect_cat /a/f "origen nuevo"
echo "ok   (A2) fs cp de 14 KiB con indirecto: mismo CRC, 28 bloques propios, un commit, +30; cambiar la copia o el origen no toca al otro; el snapshot (diff, rollback) sigue con el patrón de antes"

ok "fs write /b/r viejo" "fs write ok"
n=$(nblocks); g=$(sbgen)
ok "fs cp /a/f /b/r" "fs cp ok"
gen_is $((g + 1)) "fs cp sobre un archivo que existe: un solo commit"
expect_cat /b/r "origen nuevo"
scrub_is "$n" "fs cp sobre un archivo de igual tamaño en bloques: el viejo se libera"
echo "ok   (A3) fs cp sobre un archivo existente lo reemplaza en un commit y libera el viejo"

ok "fs mkdir /a/sub" "fs mkdir ok"
n=$(nblocks)
nope "fs cp /a/nada /b/x" "fs cp fail 7 origen-inexistente"
nope "fs cp /a/nada/f /b/x" "fs cp fail 7 origen-inexistente"
nope "fs cp /a/sub /b/x" "fs cp fail 34 origen-directorio"
nope "fs cp /a/f /b" "fs cp fail 35 destino-directorio"
nope "fs cp /a/f /nada/x" "fs cp fail 41 destino-sin-padre"
nope "fs cp /a/f /a/f/x" "fs cp fail 42 destino-padre-archivo"
nope "fs cp / /x" "fs cp fail 21 origen-raiz"
nope "fs cp /zonas/z1 /x" "fs cp fail 22 origen-zona"
nope "fs cp /a/../f /x" "fs cp fail 23 origen-componente"
nope "fs cp /a/f /" "fs cp fail 31 destino-raiz"
nope "fs cp /a/f /zonas" "fs cp fail 32 destino-zona"
nope "fs cp /a/f /b//x" "fs cp fail 33 destino-componente"
nope "fs cp /a/nombredemasiadolargo /x" "fs cp fail 30 origen-nombre"
nope "fs cp /a/f /b/nombredemasiadolargo" "fs cp fail 40 destino-nombre"
nope "fs cp /a/f" "fs cp fail 11 argumentos"
nope "fs cp /a/f /b/x /b/y" "fs cp fail 11 argumentos"
scrub_is "$n" "tras los rechazos de fs cp"
echo "ok   (A4) fs cp rechaza con códigos distintos (7 34 35 41 42 21 22 23 31 32 33 30 40 11) sin publicar ni filtrar bloques"

# Directorio con 64 entradas: 43; renombrar dentro de él sí entra.
ok "fs mkdir /full" "fs mkdir ok"
for i in $(seq -w 1 64); do ok "fs create /full/f$i" "fs create ok"; done
nope "fs create /full/f65" "fs fail 6"
nope "fs cp /a/f /full/x" "fs cp fail 43 directorio-lleno"
nope "fs mv /a/f /full/x" "fs mv fail 43 directorio-lleno"
ok "fs mv /full/f01 /full/g01" "fs mv ok"
ok "fs cp /a/f /full/f02" "fs cp ok"
expect_cat /full/f02 "origen nuevo"
ok "fs rm -r /full" "fs rm -r ok"
echo "ok   (A5) directorio con 64 entradas: cp y mv dan 43; renombrar adentro y pisar un archivo de adentro, sí"

# Disco lleno: 6, sin publicar ni filtrar. Un snapshot guarda 9 bloques de
# reserva para poder borrar después (borrar también reescribe la raíz).
ok "fs snap del s0" "fs snap del ok"
ok "fs snap del s1" "fs snap del ok"
run "fs bigw /reserva 4 1"
ok "fs snap res" "fs snap ok"
ok "fs rm /reserva" "fs rm ok"
ok "fs mkdir /lleno" "fs mkdir ok"
fill() {
    local pre=$1 kib=$2 i
    for i in $(seq -w 1 30); do
        run "fs bigw /lleno/$pre$i $kib 1"
        has "fs fail 6" && return 0
        pick "fs big w size=" >/dev/null || fail "fs bigw /lleno/$pre$i $kib: $(flat)"
    done
    fail "el disco no se llenó con archivos de $kib KiB"
}
fill g 72
fill m 8
fill k 1
for i in $(seq -w 1 30); do
    run "fs create /lleno/c$i"
    has "fs fail 6" && break
    want "fs create ok"
done
has "fs fail 6" || fail "fs create no llenó el disco"
stat_read
[ "$L" -lt 6 ] || fail "disco lleno: libres=$L"
n=$(nblocks)
nope "fs cp /a/big /b/big2" "fs cp fail 6 sin-espacio"
nope "fs mv /a/f /b/f2" "fs mv fail 6 sin-espacio"
nope "fs mv /a/sub /b/sub2" "fs mv fail 6 sin-espacio"
scrub_is "$n" "tras fs cp y fs mv sin espacio"
stat_read
expect_cat /a/f "origen nuevo"
ok "fs bigr /a/big 3" "fs big r size=14336 crc=$crc ok"
run "fs cat /b/big2"; want "fs fail 7"
run "fs cat /b/f2"; want "fs fail 7"
ok "fs snap rm res" "fs snap rm ok"
ok "fs rm -r /lleno" "fs rm -r ok"
ok "fs mv /a/f /b/f2" "fs mv ok"
expect_cat /b/f2 "origen nuevo"
stat_read
echo "ok   (A6) disco lleno (libres<6): cp y mv dan 6 sin-espacio, la generación y el scrub no cambian, huerfanos=0; liberado, mv anda"

# ====================================================================== B. mv
ok "fs format" "fs format ok"
ok "fs mkdir /c" "fs mkdir ok"
ok "fs mkdir /c/d" "fs mkdir ok"
ok "fs write /c/d/x equis" "fs write ok"
ok "fs write /c/y ye" "fs write ok"
ok "fs mkdir /e" "fs mkdir ok"
run "fs bigw /c/d/big 12 4"; pick "fs big w size=12288" >/dev/null || fail "fs bigw /c/d/big: $(flat)"
ix=$(st /c/d/x ino)
n=$(nblocks); g=$(sbgen)
ok "fs mv /c/d/x /e/x2" "fs mv ok"
gen_is $((g + 1)) "fs mv de un archivo entre subdirectorios: un solo commit"
scrub_is $((n + 1)) "fs mv de archivo: /e pasa de 0 a 1 bloque de directorio, nada más"
expect_cat /e/x2 "equis"
run "fs cat /c/d/x"; want "fs fail 7"
[ "$(st /e/x2 ino)" = "$ix" ] || fail "fs mv copió el archivo (ino $(st /e/x2 ino), antes $ix)"
ok "fs snap m1" "fs snap ok"
n=$(nblocks); g=$(sbgen)
ok "fs mv /c /e/c2" "fs mv ok"
gen_is $((g + 1)) "fs mv de un directorio con contenido: un solo commit"
scrub_is $((n + 4)) "fs mv de directorio con snapshot: raíz y /e nuevos (2+2), lo viejo lo tiene m1"
expect_cat /e/c2/y "ye"
bigr_ok /e/c2/d/big 4
run "fs cat /c/y"; want "fs fail 7"
run "fs ls /"; [ "$(ents)" = "dir:e" ] || fail "fs ls / tras mv: $(ents)"
run "fs ls /e"; [ "$(ents)" = "file:x2 dir:c2" ] || fail "fs ls /e tras mv: $(ents)"
diff_is "fs diff m1" "- /c|- /c/d|- /c/d/big|- /c/y|+ /e/c2|+ /e/c2/d|+ /e/c2/d/big|+ /e/c2/y"
run "fs snap m1 /c/y"; want "fs snap ye"
g=$(sbgen)
ok "fs mv /e/x2 /e/x3" "fs mv ok"
gen_is $((g + 1)) "renombre en el mismo directorio"
expect_cat /e/x3 "equis"
echo "ok   (B1) fs mv de archivo (mismo inodo, +1) y de directorio con 12 KiB entre subdirectorios (+4 con snapshot), renombre: un commit cada uno; m1 intacto (diff exacto)"

ok "fs mkdir /k" "fs mkdir ok"
ok "fs mkdir /h" "fs mkdir ok"
ok "fs write /h/z zeta" "fs write ok"
n=$(nblocks)
nope "fs mv / /x" "fs mv fail 21 origen-raiz"
nope "fs mv /e /e/c2/sub" "fs mv fail 38 dentro-de-si-mismo"
nope "fs mv /e/c2 /e/c2/d/z" "fs mv fail 38 dentro-de-si-mismo"
nope "fs mv /e /e/c2" "fs mv fail 38 dentro-de-si-mismo"
nope "fs mv /e/c2 /e/c2" "fs mv ok"
nope "fs mv /e/c2/ /e/c2" "fs mv ok"
nope "fs mv /e/x3 /e/c2" "fs mv fail 36 archivo-sobre-directorio"
nope "fs mv /e/c2 /e/x3" "fs mv fail 37 directorio-sobre-archivo"
nope "fs mv /k /h" "fs mv fail 14 directorio-no-vacio"
nope "fs mv /nada /x" "fs mv fail 7 origen-inexistente"
nope "fs mv /e/x3 /nada/x" "fs mv fail 41 destino-sin-padre"
nope "fs mv /e/x3 /e/x3/q" "fs mv fail 42 destino-padre-archivo"
nope "fs mv /zonas /x" "fs mv fail 22 origen-zona"
nope "fs mv /zonas/z1 /x" "fs mv fail 22 origen-zona"
nope "fs mv /e/x3 /" "fs mv fail 31 destino-raiz"
nope "fs mv /e/x3 /zonas/nueva" "fs mv fail 32 destino-zona"
nope "fs mv /e/./x3 /x" "fs mv fail 23 origen-componente"
nope "fs mv /e/x3 /e//y" "fs mv fail 33 destino-componente"
nope "fs mv /e/x3 /e/.." "fs mv fail 33 destino-componente"
nope "fs mv /e/nombredemasiadolargo /x" "fs mv fail 30 origen-nombre"
nope "fs mv /e/x3 /e/nombredemasiadolargo" "fs mv fail 40 destino-nombre"
nope "fs mv /e/x3" "fs mv fail 11 argumentos"
nope "fs mv /e/x3 /y /z" "fs mv fail 11 argumentos"
scrub_is "$n" "tras los rechazos de fs mv"
echo "ok   (B2) fs mv rechaza con códigos distintos (21 38 36 37 14 7 41 42 22 31 32 23 33 30 40 11) sin publicar; sobre sí mismo no hace nada"

ok "fs mkdir /e/vacio" "fs mkdir ok"
g=$(sbgen)
ok "fs mv /k /e/vacio" "fs mv ok"
gen_is $((g + 1)) "fs mv sobre un directorio vacío"
run "fs ls /"; [ "$(ents)" = "dir:e dir:h" ] || fail "fs ls / tras pisar vacio: $(ents)"
ok "fs mv /e/c2/d /d2" "fs mv ok"
bigr_ok /d2/big 4
ok "fs mv /h/z /e/c2/z" "fs mv ok"
expect_cat /e/c2/z "zeta"
n=$(nblocks)
stop_qemu
start_qemu
expect_cat /e/x3 "equis"
expect_cat /e/c2/y "ye"
expect_cat /e/c2/z "zeta"
bigr_ok /d2/big 4
run "fs snap m1 /c/y"; want "fs snap ye"
run "fs ls /e"; [ "$(ents)" = "dir:c2 file:x3 dir:vacio" ] || fail "fs ls /e tras reiniciar: $(ents)"
scrub_is "$n" "tras reiniciar QEMU"
echo "ok   (B3) fs mv pisa un directorio vacío, sube un directorio a la raíz; todo persiste tras reiniciar QEMU con el mismo scrub"

# ================================================================= C. rm -r
ok "fs format" "fs format ok"
ok "fs write /keep guardado" "fs write ok"
b0=$(nblocks)
[ "$b0" = 6 ] || fail "base de rm -r: bloques=$b0, esperaba 6"
ok "fs mkdir /t" "fs mkdir ok"
ok "fs mkdir /t/s" "fs mkdir ok"
ok "fs write /t/s/f efe" "fs write ok"
run "fs bigw /t/s/big 20 7"; pick "fs big w size=20480" >/dev/null || fail "fs bigw /t/s/big: $(flat)"
ok "fs write /t/g ge" "fs write ok"
# t 2, s 2, f 2, big 40 + indirecto + inodo, g 2
scrub_is $((b0 + 50)) "árbol /t armado"
ok "fs snap pre" "fs snap ok"
ok "fs write /t/s/nuevo extra" "fs write ok"
stat_read
L1=$L
g=$(sbgen)
ok "fs rm -r /t" "fs rm -r ok"
gen_is $((g + 1)) "fs rm -r: un solo commit"
stat_read
[ $((L - L1)) = 6 ] || fail "fs rm -r liberó $((L - L1)) bloques, esperaba 6 (nuevo 2, t y s después del snap 4, raíz vieja 2, menos la nueva 2)"
[ "$X" = 52 ] || fail "solo_snaps=$X tras rm -r, esperaba 52 (árbol 50 + raíz del snapshot 2)"
run "fs ls /"; [ "$(ents)" = "file:keep" ] || fail "fs ls / tras rm -r: $(ents)"
run "fs cat /t/g"; want "fs fail 7"
diff_is "fs diff pre" "- /t|- /t/s|- /t/s/f|- /t/s/big|- /t/g"
run "fs snap pre /t/g"; want "fs snap ge"
run "fs snap pre /t/s/f"; want "fs snap efe"
ok "fs rollback pre" "fs rollback ok"
bigr_ok /t/s/big 7
expect_cat /t/s/f "efe"
run "fs cat /t/s/nuevo"; want "fs fail 7"
ok "fs rm -r /t" "fs rm -r ok"
ok "fs snap del pre" "fs snap del ok"
scrub_is "$b0" "tras rm -r y snap del: vuelve a la cuenta de antes"
nope "fs rm -r /" "fs rm -r refused: raiz del sistema"
nope "fs rm -r /zonas" "fs rm -r refused: raiz de zona"
nope "fs rm -r /zonas/z1" "fs rm -r refused: raiz de zona"
nope "fs rm -r /keep/../x" "fs rm -r refused: ruta con componente vacio, . o .."
nope "fs rm -r /nada" "fs fail 7"
nope "fs rm -r /nada/x" "fs fail 7"
scrub_is "$b0" "tras los rechazos de fs rm -r"
echo "ok   (C) fs rm -r con snapshot: libera solo los 6 bloques no compartidos, solo_snaps=52, snapshot intacto (diff, snap, rollback 20 KiB); al borrarlo vuelve a $b0; / /zonas .. e inexistente rechazados sin publicar"

# ============================================================ D. cuota de zona
ok "fs mkdir /m" "fs mkdir ok"
mf /m/zq "name=zq" "program=fsw" "dquota=4"
ok "zone create /m/zq" "zone created 1 zq defined"
ok "zone dquota zq" "zone dquota zq usados=1 cuota=4"
ok "fs write /f1 uno" "fs write ok"
ok "fs write /f2 dos" "fs write ok"
run "fs bigw /big1 4 1"
n=$(nblocks)
nope "fs cp /big1 /zonas/zq/big" "fs cp fail 44 cuota-de-zona"
nope "fs cp /f1 /zonas/zq" "fs cp fail 32 destino-zona"
scrub_is "$n" "tras cp negado por la cuota"
ok "fs cp /f1 /zonas/zq/f" "fs cp ok"
ok "zone dquota zq" "zone dquota zq usados=4 cuota=4"
nope "fs mv /f2 /zonas/zq/g" "fs mv fail 44 cuota-de-zona"
ok "fs mv /zonas/zq/f /zonas/zq/f3" "fs mv ok"
ok "fs cp /zonas/zq/f3 /f4" "fs cp ok"
expect_cat /f4 "uno"
ok "zone dquota zq 8" "zone dquota zq 8 ok"
ok "fs mv /f2 /zonas/zq/g" "fs mv ok"
ok "zone dquota zq" "zone dquota zq usados=6 cuota=8"
expect_cat /zonas/zq/g "dos"
stat_read
echo "ok   (D) cuota de zona: cp y mv que no caben dan 44 sin publicar; dentro de la zona y hacia afuera pasan; con más cuota, entra"

stop_qemu
echo "ok   FS-04: fs cp, fs mv y fs rm -r"
