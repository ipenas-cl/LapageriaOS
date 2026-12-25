#!/usr/bin/env bash
# FS-03: `fs diff` entre snapshots (y contra el árbol vivo), `fs snap del`
# y `fs stat` sin ruta (uso por árbol vivo, snapshots y zonas).
#
# A. Un árbol con archivos y directorios; `snap1`; se agrega, modifica y
#    borra (archivos y un directorio con contenido) y se cambia el tipo de
#    dos entradas (archivo -> directorio y directorio -> archivo); `snap2`;
#    se modifica el vivo. `fs diff snap1 snap2`, `fs diff snap1`,
#    `fs diff snap1 live`, `fs diff snap2` y `fs diff snap2 snap1` dan
#    exactamente las líneas `+`, `-`, `M` y `T` esperadas, o `(sin cambios)`.
# B. Errores distintos: argumentos malos 11, snapA inexistente 16, snapB
#    inexistente 17; `live` y `del` no pueden ser nombre de snapshot.
# C. `fs snap del snap1` libera exactamente los 17 bloques que solo usaba
#    snap1 (libres sube 17, solo_snaps baja 17), no toca lo que comparte con
#    snap2 ni con el vivo, y `fs scrub` da ok antes y después.
# D. `fs stat` con tres zonas bajo /zonas (bloques contados a mano), un
#    snapshot que sostiene un archivo de 20 KiB borrado de una zona y su
#    `fs snap del`.
# E. Disco roto: un inodo de directorio pisado desde afuera hace que
#    `fs diff` dé `fs fail 5`; un bloque en uso marcado libre hace que
#    `fs stat` dé `fs fail 8`.
#
# En cada `fs stat` se comprueba: usados + libres = total, usados = sistema +
# vivo + solo_snaps + huerfanos, sistema = 4, huerfanos = 0 y que
# `fs scrub ok bloques=` sea 2 + vivo + solo_snaps.
#
# Sin `sleep` como sincronización: cada comando espera su prompt en COM1.
# Uso: tests/qemu_fs03_test.sh [imagen]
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
zone_is() {
    local l
    l=$(printf '%s\n' "$STATOUT" | grep -m1 "^fs stat zona $1 ") || fail "fs stat sin la zona $1: $(printf '%s' "$STATOUT" | tr '\n' '|')"
    [ "$(field "$l" bloques)" = "$2" ] || fail "zona $1: $l, esperaba bloques=$2"
}

start_qemu
ok "fs format" "fs format ok"
stat_read
[ "$S" = 0 ] && [ "$V" = 1 ] && [ "$X" = 0 ] && [ "$U" = 5 ] || fail "disco recién formateado: $(flat)"
printf '%s\n' "$OUT" | grep -q '^fs stat zona ' && fail "sin /zonas no debía haber líneas de zona"
# fs stat <ruta> sigue igual.
ok "fs write /x hola" "fs write ok"
run "fs stat /x"
pick "fs stat file size=4 blocks=1 ino=[0-9][0-9]* first=[0-9][0-9]*$" > /dev/null || fail "fs stat /x: $(flat)"
ok "fs stat /" "fs fail 11"
ok "fs stat /nada" "fs fail 7"
ok "fs rm /x" "fs rm ok"
echo "ok   fs stat sin ruta en un disco nuevo (total 1024, usados 5, vivo 1); fs stat <ruta> igual que antes"

# =============================================================== A. diff
ok "fs mkdir /d" "fs mkdir ok"
ok "fs write /d/a uno" "fs write ok"
ok "fs write /keep k" "fs write ok"
ok "fs write /mod v1" "fs write ok"
ok "fs write /gone chao" "fs write ok"
ok "fs mkdir /dgone" "fs mkdir ok"
ok "fs write /dgone/x equis" "fs write ok"
ok "fs write /t1 archivo" "fs write ok"
ok "fs mkdir /t2" "fs mkdir ok"
ok "fs mkdir /same" "fs mkdir ok"
ok "fs write /same/s igual" "fs write ok"
ok "fs snap snap1" "fs snap ok"
diff_is "fs diff snap1" ""
diff_is "fs diff snap1 live" ""
diff_is "fs diff live" ""
diff_is "fs diff snap1 snap1" ""
echo "ok   diff sin cambios: snap1 contra el vivo, contra live, live contra live y snap1 contra snap1 dan (sin cambios) y cambios=0"

ok "fs write /mod v2" "fs write ok"
ok "fs rm /gone" "fs rm ok"
ok "fs rm -r /dgone" "fs rm -r ok"
ok "fs write /new nuevo" "fs write ok"
ok "fs mkdir /nd" "fs mkdir ok"
ok "fs mkdir /nd/sub" "fs mkdir ok"
ok "fs write /nd/sub/y ye" "fs write ok"
ok "fs rm /t1" "fs rm ok"
ok "fs mkdir /t1" "fs mkdir ok"
ok "fs write /t1/dentro z" "fs write ok"
ok "fs rm /t2" "fs rm ok"
ok "fs write /t2 ahora" "fs write ok"
ok "fs write /d/a dos" "fs write ok"
ok "fs write /d/b otro" "fs write ok"
ok "fs snap snap2" "fs snap ok"
D12="- /gone|- /dgone|- /dgone/x|M /mod|M /d/a|+ /d/b|T /t1|T /t2|+ /new|+ /nd|+ /nd/sub|+ /nd/sub/y"
diff_is "fs diff snap1 snap2" "$D12"
diff_is "fs diff snap1" "$D12"
diff_is "fs diff snap2" ""
diff_is "fs diff snap2 live" ""
diff_is "fs diff snap2 snap1" "+ /gone|+ /dgone|+ /dgone/x|M /mod|M /d/a|- /d/b|T /t1|T /t2|- /new|- /nd|- /nd/sub|- /nd/sub/y"
echo "ok   diff snap1 snap2: - (archivo y directorio con hijos), M (mismo tamaño y distinto), + (archivo y directorio anidado), T (archivo<->directorio); al revés invierte + y -"

# Cambios en el vivo después de snap2.
ok "fs write /keep kk" "fs write ok"
ok "fs write /same/s igual" "fs write ok"
ok "fs rm /d/b" "fs rm ok"
diff_is "fs diff snap2" "M /keep|M /same/s|- /d/b"
diff_is "fs diff snap2 live" "M /keep|M /same/s|- /d/b"
diff_is "fs diff snap1 live" "- /gone|- /dgone|- /dgone/x|M /mod|M /d/a|T /t1|T /t2|+ /new|+ /nd|+ /nd/sub|+ /nd/sub/y|M /keep|M /same/s"
diff_is "fs diff live snap2" "M /keep|M /same/s|+ /d/b"
echo "ok   diff contra el vivo: M /keep (otro tamaño), M /same/s (mismo texto reescrito: inodo nuevo), - /d/b"

# =============================================================== B. errores
ok "fs diff" "fs fail 11"
ok "fs diff snap1 snap2 extra" "fs fail 11"
ok "fs diff nombremuylargo" "fs fail 11"
ok "fs diff snap1 nombremuylargo" "fs fail 11"
ok "fs diff abcdefghijklmnopq" "fs fail 11"
ok "fs diff nada" "fs fail 16"
ok "fs diff nada snap1" "fs fail 16"
ok "fs diff nada nada2" "fs fail 16"
ok "fs diff snap1 nada" "fs fail 17"
ok "fs diff live nada" "fs fail 17"
ok "fs snap live" "fs fail 11"
ok "fs snap rm" "fs fail 7"
ok "fs snap del" "fs fail 11"
ok "fs snap del nada" "fs fail 7"
ok "fs snap del snap1 snap2" "fs fail 11"
run "fs ls"
printf '%s\n' "$OUT" | grep -q '^fs ' || fail "fs ls tras errores: $(flat)"
echo "ok   errores distintos: argumentos 11, snapA inexistente 16, snapB inexistente 17; live y del reservados; snap del sin nombre 11, inexistente 7"

# =============================================================== C. snap del
stat_read
[ "$S" = 2 ] || fail "esperaba 2 snapshots: $(flat)"
L0=$L X0=$X V0=$V
# Lo que solo sostiene snap1: su raíz 2, /d 2, /d/a 2, /mod 2, /gone 2,
# /dgone 2, /dgone/x 2, /t1 (archivo) 2, /t2 (directorio vacío) 1 = 17.
ok "fs snap del snap1" "fs snap del ok"
stat_read
[ "$S" = 1 ] || fail "tras snap del: snaps=$S"
[ $((L - L0)) = 17 ] || fail "snap del snap1: libres $L0 -> $L, esperaba +17"
[ $((X0 - X)) = 17 ] || fail "snap del snap1: solo_snaps $X0 -> $X, esperaba -17"
[ "$V" = "$V0" ] || fail "snap del snap1 cambió vivo ($V0 -> $V)"
ok "fs diff snap1" "fs fail 16"
ok "fs diff snap2 snap1" "fs fail 17"
ok "fs snap del snap1" "fs fail 7"
run "fs snap snap1 /keep"; want "fs fail 7"
run "fs snap snap2 /keep"; want "fs snap k"
run "fs snap snap2 /same/s"; want "fs snap igual"
run "fs snap snap2 /d/b"; want "fs snap otro"
run "fs snap snap2 /nd/sub/y"; want "fs snap ye"
run "fs cat /keep"; want "fs live kk"
run "fs cat /d/a"; want "fs live dos"
run "fs cat /t1/dentro"; want "fs live z"
diff_is "fs diff snap2" "M /keep|M /same/s|- /d/b"
echo "ok   snap del snap1: libres +17 y solo_snaps -17 (contado a mano), vivo igual, snap2 y el vivo se leen intactos, scrub ok antes y después"
# snap rm sigue igual.
ok "fs snap snap3" "fs snap ok"
ok "fs snap rm snap3" "fs snap rm ok"
ok "fs snap del snap2" "fs snap del ok"
stat_read
[ "$S" = 0 ] && [ "$X" = 0 ] || fail "sin snapshots: $(flat)"

# =============================================================== D. zonas
ok "zone create z1 12" "zone created 1"
run "zone create z2 12"; pick "zone created " > /dev/null || fail "zone create z2: $(flat)"
run "zone create z3 12"; pick "zone created " > /dev/null || fail "zone create z3: $(flat)"
ok "fs write /zonas/z1/a hola" "fs write ok"
run "fs bigw /zonas/z1/g 20 1"; pick "fs big w size=20480 " > /dev/null || fail "bigw: $(flat)"
ok "fs write /zonas/z2/b chao" "fs write ok"
ok "fs mkdir /zonas/z2/s" "fs mkdir ok"
ok "fs write /zonas/z2/s/c x" "fs write ok"
stat_read
# z1: directorio 2 + a 2 + g (40 datos + indirecto + inodo) 42 = 46;
# z2: directorio 2 + b 2 + s 2 + c 2 = 8; z3: directorio vacío 1.
zone_is z1 46
zone_is z2 8
zone_is z3 1
[ "$S" = 0 ] && [ "$X" = 0 ] || fail "zonas sin snapshot: $(flat)"
ok "fs snap sz" "fs snap ok"
stat_read
L1=$L X1=$X
ok "fs rm /zonas/z1/g" "fs rm ok"
stat_read
zone_is z1 4
zone_is z2 8
# g (42) y las versiones viejas de z1, /zonas y la raíz (2 cada una).
[ $((X - X1)) = 48 ] || fail "rm de g con snapshot: solo_snaps $X1 -> $X, esperaba +48"
# El rm escribe raíz, /zonas y z1 nuevos: 6 bloques menos libres.
[ $((L1 - L)) = 6 ] || fail "rm de g con snapshot: libres $L1 -> $L, esperaba -6"
L2=$L
diff_is "fs diff sz" "- /zonas/z1/g"
ok "fs snap del sz" "fs snap del ok"
stat_read
[ $((L - L2)) = 48 ] || fail "snap del sz: libres $L2 -> $L, esperaba +48"
[ "$X" = 0 ] || fail "snap del sz: solo_snaps=$X"
zone_is z1 4
echo "ok   fs stat por zona: z1 46, z2 8, z3 1; con un snapshot, borrar g de z1 pasa 48 bloques a solo_snaps; snap del sz los libera"

# =============================================================== E. disco roto
ok "fs snap e1" "fs snap ok"
ok "fs write /d/c cambio" "fs write ok"
run "fs stat /d"
dino=$(field "$(pick 'fs stat dir')" ino)
[ -n "$dino" ] || fail "fs stat /d: $(flat)"
diff_is "fs diff e1" "+ /d/c"
stop_qemu
printf '\377' | dd of="$DATA" bs=1 seek=$((dino * 1024 + 2)) conv=notrunc status=none
start_qemu
ok "fs diff e1" "fs fail 5"
ok "fs diff e1 nada" "fs fail 17"
echo "ok   un inodo de directorio pisado desde afuera: fs diff da fs fail 5 (E/S), distinto de 16/17/11"
ok "fs format" "fs format ok"
ok "fs write /k uno" "fs write ok"
run "fs stat /k"
kino=$(field "$(pick 'fs stat file')" ino)
ok "fs unmark $kino" "fs unmark ok"
ok "fs stat" "fs fail 8"
run "fs scrub"; want "fs scrub bad bloque=$kino"
echo "ok   un bloque en uso marcado libre: fs stat da fs fail 8 y no inventa cuentas"

run "version"
printf '%s\n' "$OUT" | grep -q 'LapageriaOS' || fail "el shell no sigue vivo"
echo "ok   fs03: diff, snap del y stat de uso"
